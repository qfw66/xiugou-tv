#ifndef RUNNER_WINDOW_CORNER_POLICY_H_
#define RUNNER_WINDOW_CORNER_POLICY_H_

#include <windows.h>
#include <dwmapi.h>

// Attribute/value constants also work with SDKs predating Windows 11.
inline constexpr DWORD kWindowCornerPreference = 33;
inline constexpr DWORD kWindowCornerSquare = 1;
inline constexpr DWORD kWindowCornerRound = 2;

inline int WindowCornerDiameter(UINT dpi) {
  return MulDiv(16, dpi ? static_cast<int>(dpi) : USER_DEFAULT_SCREEN_DPI,
                USER_DEFAULT_SCREEN_DPI);
}

struct WindowCornerApi {
  decltype(&::DwmSetWindowAttribute) set_attribute = ::DwmSetWindowAttribute;
  decltype(&::CreateRoundRectRgn) create_region = ::CreateRoundRectRgn;
  decltype(&::SetWindowRgn) set_region = ::SetWindowRgn;
  decltype(&::DeleteObject) delete_object = ::DeleteObject;
};

// Owns policy state, never an HRGN: SetWindowRgn takes ownership on success.
// Normal and PiP windows share the rounded policy; maximize/fullscreen are square.
class WindowCornerPolicy {
 public:
  explicit WindowCornerPolicy(WindowCornerApi api = {}) : api_(api) {}

  void Update(HWND window, bool fullscreen, bool force = false) {
    if (!window || applying_ || ::IsIconic(window)) return;
    if (window_ != window) {
      window_ = window;
      region_fallback_ = false;
      region_applied_ = false;
      preference_ = 0;
    }
    const bool square = fullscreen || ::IsZoomed(window);
    const DWORD preference = square ? kWindowCornerSquare : kWindowCornerRound;
    if (!region_fallback_) {
      if (!force && preference_ == preference) return;
      const HRESULT result = api_.set_attribute(
          window, kWindowCornerPreference, &preference, sizeof(preference));
      if (SUCCEEDED(result)) {
        preference_ = preference;
        return;
      }
      // Only an unsupported attribute selects the Windows 10 compatibility
      // path. Transient DWM failures must not disable native Windows 11 corners.
      if (result != E_INVALIDARG && result != E_NOTIMPL &&
          result != HRESULT_FROM_WIN32(ERROR_NOT_SUPPORTED)) return;
      region_fallback_ = true;
    }

    if (square) {
      if (!region_applied_) return;
      applying_ = true;
      if (api_.set_region(window, nullptr, TRUE)) region_applied_ = false;
      applying_ = false;
      return;
    }
    RECT rect{};
    if (!::GetWindowRect(window, &rect)) return;
    const int width = rect.right - rect.left;
    const int height = rect.bottom - rect.top;
    const int diameter = WindowCornerDiameter(::GetDpiForWindow(window));
    if (width <= 0 || height <= 0 ||
        (region_applied_ && width_ == width && height_ == height &&
         diameter_ == diameter && !force)) return;
    HRGN region = api_.create_region(0, 0, width + 1, height + 1,
                                    diameter, diameter);
    if (!region) return;
    // SetWindowRgn sends window-position messages synchronously. Avoid
    // reentering before the successful region's dimensions have been recorded.
    applying_ = true;
    if (api_.set_region(window, region, TRUE)) {
      region_applied_ = true;
      width_ = width;
      height_ = height;
      diameter_ = diameter;
    } else {
      api_.delete_object(region);
    }
    applying_ = false;
  }

 private:
  WindowCornerApi api_;
  HWND window_ = nullptr;
  bool applying_ = false;
  bool region_fallback_ = false;
  bool region_applied_ = false;
  DWORD preference_ = 0;
  int width_ = 0;
  int height_ = 0;
  int diameter_ = 0;
};

#endif  // RUNNER_WINDOW_CORNER_POLICY_H_
