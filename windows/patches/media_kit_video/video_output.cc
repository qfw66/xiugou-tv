// Based on media_kit_video 1.3.1 windows/video_output.cc (MIT License).
// Patched for Windows thread-safety during texture resize/unregistration:
// - Never publish texture_id_ before the descriptor/variant are inserted into
//   textures_ / pixel_buffer_textures_ under textures_mutex_.
// - Clear texture_id_ under textures_mutex_ before unregistering/resizing
//   surface_manager_ so concurrent Flutter raster callbacks cannot read a
//   resizing surface or throw std::out_of_range from unordered_map::at().
// - Use map::find() and guard callbacks against escaping C++ exceptions across
//   flutter_windows.dll's noexcept texture callback boundary.
// - Guard ~VideoOutput() when texture_id_ is 0 so destruction never deadlocks.

#include "video_output.h"

#include <algorithm>
#include <iostream>
#include <memory>

// Limit the frame size to 1080p in software rendering.
// This is for performance reasons & to avoid allocating too much memory.
#define SW_RENDERING_MAX_WIDTH 1920
#define SW_RENDERING_MAX_HEIGHT 1080
#define SW_RENDERING_PIXEL_BUFFER_SIZE \
  (SW_RENDERING_MAX_WIDTH) * (SW_RENDERING_MAX_HEIGHT) * (4)

VideoOutput::VideoOutput(int64_t handle,
                         VideoOutputConfiguration configuration,
                         flutter::PluginRegistrarWindows* registrar,
                         ThreadPool* thread_pool_ref)
    : handle_(reinterpret_cast<mpv_handle*>(handle)),
      width_(configuration.width),
      height_(configuration.height),
      configuration_(configuration),
      registrar_(registrar),
      thread_pool_ref_(thread_pool_ref) {
  // The constructor must be invoked through the thread pool, because
  // |ANGLESurfaceManager| & libmpv render context creation can conflict with
  // the existing |Render| or |Resize| calls from another |VideoOutput|
  // instances (which will result in access violation).
  auto future = thread_pool_ref_->Post([&]() {
    mpv_set_option_string(handle_, "video-sync", "audio");
    mpv_set_option_string(handle_, "video-timing-offset", "0");
    // First try to initialize video playback with hardware acceleration &
    // |ANGLESurfaceManager|, use S/W API as fallback.
    auto is_hardware_acceleration_enabled = false;
    // Attempt to use H/W rendering.
    if (configuration.enable_hardware_acceleration) {
      try {
        // OpenGL context needs to be set before |mpv_render_context_create|.
        surface_manager_ = std::make_unique<ANGLESurfaceManager>(
            static_cast<int32_t>(width_.value_or(1)),
            static_cast<int32_t>(height_.value_or(1)));
        surface_manager_->MakeCurrent(true);
        Resize(width_.value_or(1), height_.value_or(1));
        mpv_opengl_init_params gl_init_params{
            [](auto, auto name) {
              return reinterpret_cast<void*>(eglGetProcAddress(name));
            },
            nullptr,
        };
        mpv_render_param params[] = {
            {MPV_RENDER_PARAM_API_TYPE,
             const_cast<char*>(MPV_RENDER_API_TYPE_OPENGL)},
            {MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, &gl_init_params},
            {MPV_RENDER_PARAM_INVALID, nullptr},
        };
        // Create render context.
        if (mpv_render_context_create(&render_context_, handle_, params) == 0) {
          mpv_render_context_set_update_callback(
              render_context_,
              [](void* context) {
                // Notify Flutter that a new frame is available. The actual
                // rendering will take place in the |Render| method, which will
                // be called by Flutter on the render thread.
                auto that = reinterpret_cast<VideoOutput*>(context);
                that->NotifyRender();
              },
              reinterpret_cast<void*>(this));
          // Set flag to true, indicating that H/W rendering is supported.
          is_hardware_acceleration_enabled = true;
          std::cout << "media_kit: VideoOutput: Using H/W rendering."
                    << std::endl;
        }
      } catch (...) {
        // Do nothing.
        // Likely received an |std::runtime_error| from |ANGLESurfaceManager|,
        // which indicates that H/W rendering is not supported.
      }
    }
    if (!is_hardware_acceleration_enabled) {
      std::cout << "media_kit: VideoOutput: Using S/W rendering." << std::endl;
      // Allocate a "large enough" buffer ahead of time.
      pixel_buffer_ =
          std::make_unique<uint8_t[]>(SW_RENDERING_PIXEL_BUFFER_SIZE);
      Resize(width_.value_or(1), height_.value_or(1));
      mpv_render_param params[] = {
          {MPV_RENDER_PARAM_API_TYPE,
           const_cast<char*>(MPV_RENDER_API_TYPE_SW)},
          {MPV_RENDER_PARAM_INVALID, nullptr},
      };
      if (mpv_render_context_create(&render_context_, handle_, params) == 0) {
        mpv_render_context_set_update_callback(
            render_context_,
            [](void* context) {
              // Notify Flutter that a new frame is available. The actual
              // rendering will take place in the |Render| method, which will
              // be called by Flutter on the render thread.
              auto that = reinterpret_cast<VideoOutput*>(context);
              that->NotifyRender();
            },
            reinterpret_cast<void*>(this));
      }
    }
  });
  future.wait();
}

VideoOutput::~VideoOutput() {
  int64_t texture_id_to_unregister = 0;
  {
    std::lock_guard<std::mutex> lock(textures_mutex_);
    destroyed_ = true;
    texture_id_to_unregister = texture_id_;
    texture_id_ = 0;
  }
  auto promise = std::make_shared<std::promise<void>>();
  auto future = promise->get_future();
  auto cleanup_on_pool = [this, promise, id = texture_id_to_unregister]() {
    thread_pool_ref_->Post([this, promise, id]() {
      if (id) {
        std::cout << "media_kit: VideoOutput: Free Texture: " << id
                  << std::endl;
      }
      std::cout << "VideoOutput::~VideoOutput: "
                << reinterpret_cast<int64_t>(handle_) << std::endl;
      {
        std::lock_guard<std::mutex> lock(textures_mutex_);
        texture_id_ = 0;
        texture_variants_.clear();
        // H/W
        textures_.clear();
        // S/W
        pixel_buffer_textures_.clear();
        // Free (call destructor) |ANGLESurfaceManager| through the thread
        // pool. This will ensure synchronized EGL or ANGLE usage & won't
        // conflict with |Render| or |CheckAndResize| of other
        // |VideoOutput|s.
        surface_manager_.reset(nullptr);
      }
      promise->set_value();
    });
  };
  if (texture_id_to_unregister) {
    registrar_->texture_registrar()->UnregisterTexture(
        texture_id_to_unregister, [cleanup_on_pool]() { cleanup_on_pool(); });
  } else {
    cleanup_on_pool();
  }

  future.wait();

  thread_pool_ref_->Post([render_context = render_context_]() {
    if (render_context != nullptr) {
      mpv_render_context_free(render_context);
    }
  });
}

void VideoOutput::NotifyRender() {
  {
    std::lock_guard<std::mutex> lock(textures_mutex_);
    if (destroyed_) {
      return;
    }
  }
  thread_pool_ref_->Post(std::bind(&VideoOutput::CheckAndResize, this));
  thread_pool_ref_->Post(std::bind(&VideoOutput::Render, this));
}

void VideoOutput::Render() {
  int64_t active_texture_id = 0;
  {
    std::lock_guard<std::mutex> lock(textures_mutex_);
    if (destroyed_ || texture_id_ == 0) {
      return;
    }
    active_texture_id = texture_id_;
  }
  // H/W
  if (surface_manager_ != nullptr) {
    surface_manager_->Draw([&]() {
      mpv_opengl_fbo fbo{
          0,
          surface_manager_->width(),
          surface_manager_->height(),
          0,
      };
      mpv_render_param params[]{
          {MPV_RENDER_PARAM_OPENGL_FBO, &fbo},
          {MPV_RENDER_PARAM_INVALID, nullptr},
      };
      mpv_render_context_render(render_context_, params);
    });
  }
  // S/W
  if (pixel_buffer_ != nullptr) {
    int32_t size[2] = {0, 0};
    {
      std::lock_guard<std::mutex> lock(textures_mutex_);
      auto it = pixel_buffer_textures_.find(active_texture_id);
      if (destroyed_ || it == pixel_buffer_textures_.end() || !it->second) {
        return;
      }
      size[0] = static_cast<int32_t>(it->second->width);
      size[1] = static_cast<int32_t>(it->second->height);
    }
    auto pitch = 4 * size[0];
    mpv_render_param params[]{
        {MPV_RENDER_PARAM_SW_SIZE, size},
        {MPV_RENDER_PARAM_SW_FORMAT, const_cast<char*>("rgb0")},
        {MPV_RENDER_PARAM_SW_STRIDE, &pitch},
        {MPV_RENDER_PARAM_SW_POINTER, pixel_buffer_.get()},
        {MPV_RENDER_PARAM_INVALID, nullptr},
    };
    mpv_render_context_render(render_context_, params);
  }
  try {
    // Notify Flutter that a new frame is available.
    registrar_->texture_registrar()->MarkTextureFrameAvailable(
        active_texture_id);
  } catch (...) {
    // Prevent any redundant exceptions if the texture is unregistered etc.
  }
}

void VideoOutput::SetTextureUpdateCallback(
    std::function<void(int64_t, int64_t, int64_t)> callback) {
  int64_t current_id = 0;
  std::function<void(int64_t, int64_t, int64_t)> cb_copy;
  {
    std::lock_guard<std::mutex> lock(textures_mutex_);
    texture_update_callback_ = std::move(callback);
    current_id = texture_id_;
    cb_copy = texture_update_callback_;
  }
  if (cb_copy) {
    cb_copy(current_id, GetVideoWidth(), GetVideoHeight());
  }
}

void VideoOutput::SetSize(std::optional<int64_t> width,
                          std::optional<int64_t> height) {
  thread_pool_ref_->Post([this, width, height]() {
    {
      std::lock_guard<std::mutex> lock(textures_mutex_);
      if (destroyed_) {
        return;
      }
    }
    if (width.has_value()) {
      // H/W
      if (surface_manager_ != nullptr) {
        width_ = width.value();
      }
      // S/W
      if (pixel_buffer_ != nullptr) {
        // Limit width if software rendering is being used.
        width_ = std::clamp(width.value(), static_cast<int64_t>(0),
                            static_cast<int64_t>(SW_RENDERING_MAX_WIDTH));
      }
    } else {
      width_ = std::nullopt;
    }
    if (height.has_value()) {
      // H/W
      if (surface_manager_ != nullptr) {
        height_ = height.value();
      }
      // S/W
      if (pixel_buffer_ != nullptr) {
        // Limit width if software rendering is being used.
        height_ = std::clamp(height.value(), static_cast<int64_t>(0),
                             static_cast<int64_t>(SW_RENDERING_MAX_HEIGHT));
      }
    } else {
      height_ = std::nullopt;
    }
  });
}

void VideoOutput::CheckAndResize() {
  int64_t active_texture_id = 0;
  {
    std::lock_guard<std::mutex> lock(textures_mutex_);
    if (destroyed_) {
      return;
    }
    active_texture_id = texture_id_;
  }
  // Check if a new texture with different dimensions is needed.
  auto required_width = GetVideoWidth(), required_height = GetVideoHeight();
  if (required_width < 1 || required_height < 1) {
    // Invalid.
    return;
  }
  int64_t current_width = -1, current_height = -1;
  if (surface_manager_ != nullptr) {
    current_width = surface_manager_->width();
    current_height = surface_manager_->height();
  }
  if (pixel_buffer_ != nullptr) {
    std::lock_guard<std::mutex> lock(textures_mutex_);
    auto it = pixel_buffer_textures_.find(active_texture_id);
    if (it != pixel_buffer_textures_.end() && it->second) {
      current_width = static_cast<int64_t>(it->second->width);
      current_height = static_cast<int64_t>(it->second->height);
    }
  }
  if (required_width == current_width && required_height == current_height) {
    // No creation of new texture required.
    return;
  }
  Resize(required_width, required_height);
}

void VideoOutput::Resize(int64_t required_width, int64_t required_height) {
  std::cout << required_width << " " << required_height << std::endl;
  int64_t old_texture_id = 0;
  {
    std::lock_guard<std::mutex> lock(textures_mutex_);
    if (destroyed_) {
      return;
    }
    old_texture_id = texture_id_;
    // Clear texture_id_ under textures_mutex_ before unregistering or resizing
    // surface_manager_ so concurrent Flutter raster callbacks observe 0.
    texture_id_ = 0;
  }
  // Unregister previously registered texture & delete underlying objects.
  if (old_texture_id) {
    registrar_->texture_registrar()->UnregisterTexture(
        old_texture_id, [this, id = old_texture_id]() {
          if (id) {
            std::cout << "media_kit: VideoOutput: Free Texture: " << id
                      << std::endl;
            std::lock_guard<std::mutex> lock(textures_mutex_);
            if (destroyed_) {
              return;
            }
            texture_variants_.erase(id);
            // H/W
            textures_.erase(id);
            // S/W
            pixel_buffer_textures_.erase(id);
          }
        });
  }
  // H/W
  if (surface_manager_ != nullptr) {
    // Destroy internal ID3D11Texture2D & EGLSurface & create new with updated
    // dimensions while preserving previous EGLDisplay & EGLContext.
    try {
      surface_manager_->SetSize(static_cast<int32_t>(required_width),
                                static_cast<int32_t>(required_height));
    } catch (...) {
      return;
    }
    auto texture = std::make_unique<FlutterDesktopGpuSurfaceDescriptor>();
    texture->struct_size = sizeof(FlutterDesktopGpuSurfaceDescriptor);
    texture->handle = surface_manager_->handle();
    texture->width = texture->visible_width = surface_manager_->width();
    texture->height = texture->visible_height = surface_manager_->height();
    texture->release_context = nullptr;
    texture->release_callback = [](void*) {};
    texture->format = kFlutterDesktopPixelFormatBGRA8888;
    auto texture_variant =
        std::make_unique<flutter::TextureVariant>(flutter::GpuSurfaceTexture(
            kFlutterDesktopGpuSurfaceTypeDxgiSharedHandle,
            [this](size_t, size_t) -> const FlutterDesktopGpuSurfaceDescriptor* {
              try {
                std::lock_guard<std::mutex> lock(textures_mutex_);
                if (destroyed_ || texture_id_ == 0 ||
                    surface_manager_ == nullptr) {
                  return nullptr;
                }
                auto it = textures_.find(texture_id_);
                if (it == textures_.end() || !it->second) {
                  return nullptr;
                }
                surface_manager_->Read();
                return it->second.get();
              } catch (...) {
                return nullptr;
              }
            }));
    // Register new texture into a local first; publish texture_id_ only after
    // textures_ contains it under textures_mutex_.
    const int64_t new_texture_id =
        registrar_->texture_registrar()->RegisterTexture(texture_variant.get());
    std::cout << "media_kit: VideoOutput: Create Texture: " << new_texture_id
              << std::endl;
    std::function<void(int64_t, int64_t, int64_t)> cb_copy;
    bool active = false;
    {
      std::lock_guard<std::mutex> lock(textures_mutex_);
      if (!destroyed_ && new_texture_id != 0) {
        textures_.emplace(new_texture_id, std::move(texture));
        texture_variants_.emplace(new_texture_id, std::move(texture_variant));
        texture_id_ = new_texture_id;
        cb_copy = texture_update_callback_;
        active = true;
      }
    }
    if (!active) {
      if (new_texture_id != 0) {
        auto keep_variant = std::shared_ptr<flutter::TextureVariant>(
            std::move(texture_variant));
        registrar_->texture_registrar()->UnregisterTexture(
            new_texture_id, [keep_variant]() {});
      }
      return;
    }
    // Notify public texture update callback.
    if (cb_copy) {
      cb_copy(new_texture_id, required_width, required_height);
    }
  }
  // S/W
  if (pixel_buffer_ != nullptr) {
    auto pixel_buffer_texture = std::make_unique<FlutterDesktopPixelBuffer>();
    pixel_buffer_texture->buffer = pixel_buffer_.get();
    pixel_buffer_texture->width = required_width;
    pixel_buffer_texture->height = required_height;
    pixel_buffer_texture->release_context = nullptr;
    pixel_buffer_texture->release_callback = [](void*) {};
    auto texture_variant = std::make_unique<flutter::TextureVariant>(
        flutter::PixelBufferTexture(
            [this](size_t, size_t) -> const FlutterDesktopPixelBuffer* {
              try {
                std::lock_guard<std::mutex> lock(textures_mutex_);
                if (destroyed_ || texture_id_ == 0) {
                  return nullptr;
                }
                auto it = pixel_buffer_textures_.find(texture_id_);
                if (it == pixel_buffer_textures_.end() || !it->second) {
                  return nullptr;
                }
                return it->second.get();
              } catch (...) {
                return nullptr;
              }
            }));
    // Register new texture into a local first; publish texture_id_ only after
    // pixel_buffer_textures_ contains it under textures_mutex_.
    const int64_t new_texture_id =
        registrar_->texture_registrar()->RegisterTexture(texture_variant.get());
    std::cout << "media_kit: VideoOutput: Create Texture: " << new_texture_id
              << std::endl;
    std::function<void(int64_t, int64_t, int64_t)> cb_copy;
    bool active = false;
    {
      std::lock_guard<std::mutex> lock(textures_mutex_);
      if (!destroyed_ && new_texture_id != 0) {
        pixel_buffer_textures_.emplace(new_texture_id,
                                       std::move(pixel_buffer_texture));
        texture_variants_.emplace(new_texture_id, std::move(texture_variant));
        texture_id_ = new_texture_id;
        cb_copy = texture_update_callback_;
        active = true;
      }
    }
    if (!active) {
      if (new_texture_id != 0) {
        auto keep_variant = std::shared_ptr<flutter::TextureVariant>(
            std::move(texture_variant));
        registrar_->texture_registrar()->UnregisterTexture(
            new_texture_id, [keep_variant]() {});
      }
      return;
    }
    // Notify public texture update callback.
    if (cb_copy) {
      cb_copy(new_texture_id, required_width, required_height);
    }
  }
}

int64_t VideoOutput::GetVideoWidth() {
  // Fixed width.
  if (width_) {
    return width_.value();
  }
  // Video resolution dependent width.
  int64_t width = 0;
  int64_t height = 0;

  mpv_node params;
  if (mpv_get_property(handle_, "video-out-params", MPV_FORMAT_NODE, &params) <
      0) {
    return 0;
  }

  int64_t dw = 0, dh = 0, rotate = 0;
  if (params.format == MPV_FORMAT_NODE_MAP) {
    for (int32_t i = 0; i < params.u.list->num; i++) {
      char* key = params.u.list->keys[i];
      auto value = params.u.list->values[i];
      if (value.format == MPV_FORMAT_INT64) {
        if (strcmp(key, "dw") == 0) {
          dw = value.u.int64;
        }
        if (strcmp(key, "dh") == 0) {
          dh = value.u.int64;
        }
        if (strcmp(key, "rotate") == 0) {
          rotate = value.u.int64;
        }
      }
    }
    mpv_free_node_contents(&params);
  }

  width = rotate == 0 || rotate == 180 ? dw : dh;
  height = rotate == 0 || rotate == 180 ? dh : dw;

  if (pixel_buffer_ != nullptr) {
    // Make sure |width| & |height| fit between |SW_RENDERING_MAX_WIDTH| &
    // |SW_RENDERING_MAX_HEIGHT| while maintaining aspect-ratio.
    if (width >= SW_RENDERING_MAX_WIDTH) {
      return SW_RENDERING_MAX_WIDTH;
    }
    if (height >= SW_RENDERING_MAX_HEIGHT) {
      return width / height * SW_RENDERING_MAX_HEIGHT;
    }
  }

  return width;
}

int64_t VideoOutput::GetVideoHeight() {
  // Fixed height.
  if (height_) {
    return height_.value();
  }
  // Video resolution dependent height.
  int64_t width = 0;
  int64_t height = 0;

  mpv_node params;
  if (mpv_get_property(handle_, "video-out-params", MPV_FORMAT_NODE, &params) <
      0) {
    return 0;
  }

  int64_t dw = 0, dh = 0, rotate = 0;
  if (params.format == MPV_FORMAT_NODE_MAP) {
    for (int32_t i = 0; i < params.u.list->num; i++) {
      char* key = params.u.list->keys[i];
      auto value = params.u.list->values[i];
      if (value.format == MPV_FORMAT_INT64) {
        if (strcmp(key, "dw") == 0) {
          dw = value.u.int64;
        }
        if (strcmp(key, "dh") == 0) {
          dh = value.u.int64;
        }
        if (strcmp(key, "rotate") == 0) {
          rotate = value.u.int64;
        }
      }
    }
    mpv_free_node_contents(&params);
  }

  width = rotate == 0 || rotate == 180 ? dw : dh;
  height = rotate == 0 || rotate == 180 ? dh : dw;

  if (pixel_buffer_ != nullptr) {
    // Make sure |width| & |height| fit between |SW_RENDERING_MAX_WIDTH| &
    // |SW_RENDERING_MAX_HEIGHT| while maintaining aspect-ratio.
    if (height >= SW_RENDERING_MAX_HEIGHT) {
      return SW_RENDERING_MAX_HEIGHT;
    }
    if (width >= SW_RENDERING_MAX_WIDTH) {
      return height / width * SW_RENDERING_MAX_WIDTH;
    }
  }

  return height;
}
