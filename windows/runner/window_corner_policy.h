#ifndef RUNNER_WINDOW_CORNER_POLICY_H_
#define RUNNER_WINDOW_CORNER_POLICY_H_

#include <windows.h>
#include <dwmapi.h>

#include <cmath>

// Attribute/value constants also work with SDKs predating Windows 11.
inline constexpr DWORD kWindowCornerPreference = 33;
inline constexpr DWORD kWindowCornerSquare = 1;
inline constexpr DWORD kWindowCornerRound = 2;
inline constexpr int kWindowCornerRadiusDip = 8;

inline int WindowCornerDiameter(UINT dpi) {
  return MulDiv(2 * kWindowCornerRadiusDip,
                dpi ? static_cast<int>(dpi) : USER_DEFAULT_SCREEN_DPI,
                USER_DEFAULT_SCREEN_DPI);
}

// A binary HRGN must include the entire antialiasing fringe. In each row,
// keep a pixel if its innermost point lies inside the quarter circle.
inline HRGN WindowCornerCoverage(int width, int height, UINT dpi) {
  const double radius = kWindowCornerRadiusDip *
      static_cast<double>(dpi ? dpi : USER_DEFAULT_SCREEN_DPI) /
      USER_DEFAULT_SCREEN_DPI;
  const int rows = static_cast<int>(std::ceil(radius));
  if (width < rows * 2 || height < rows * 2) return nullptr;
  HRGN result = ::CreateRectRgn(0, rows, width, height - rows);
  if (!result) return nullptr;
  HRGN band = ::CreateRectRgn(0, 0, 0, 0);
  if (!band) {
    ::DeleteObject(result);
    return nullptr;
  }
  int previous = width;
  for (int y = 0; y < rows; ++y) {
    const double dy = radius - y - 1;
    const int inset = dy <= 0 ? 0 : static_cast<int>(
        radius - std::sqrt(radius * radius - dy * dy));
    if (inset == previous) continue;
    // Nested bands add the same span at the top and bottom in one operation.
    if (!::SetRectRgn(band, inset, y, width - inset, height - y) ||
        ::CombineRgn(result, result, band, RGN_OR) == ERROR) {
      ::DeleteObject(result);
      result = nullptr;
      break;
    }
    if (inset == 0) break;
    previous = inset;
  }
  ::DeleteObject(band);
  return result;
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

  // Maximized and fullscreen windows still use this policy on restore.
  bool UsesRegionFallback() const { return region_fallback_; }

  // Flutter opts in only when it can paint the matching alpha mask. Keep the
  // original region for older clients and when composition is unavailable.
  bool EnableAlpha(HWND window, bool fullscreen) {
    if (!window || window != window_ || !region_fallback_) return false;
    HRGN empty = ::CreateRectRgn(0, 0, 0, 0);
    if (!empty) return false;
    DWM_BLURBEHIND options{};
    options.dwFlags = DWM_BB_ENABLE | DWM_BB_BLURREGION;
    options.fEnable = TRUE;
    options.hRgnBlur = empty;
    const HRESULT hr = ::DwmEnableBlurBehindWindow(window, &options);
    ::DeleteObject(empty);
    if (FAILED(hr)) return false;
    alpha_ = true;
    Update(window, fullscreen, true);
    return true;
  }

  void Update(HWND window, bool fullscreen, bool force = false) {
    if (!window || applying_ || ::IsIconic(window)) return;
    if (window_ != window) {
      window_ = window;
      region_fallback_ = false;
      region_applied_ = false;
      alpha_ = false;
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
    const UINT dpi = ::GetDpiForWindow(window);
    if (width <= 0 || height <= 0 ||
        (region_applied_ && width_ == width && height_ == height &&
         dpi_ == dpi && !force)) return;
    const int diameter = WindowCornerDiameter(dpi);
    HRGN region = alpha_ ? WindowCornerCoverage(width, height, dpi)
                         : api_.create_region(0, 0, width + 1, height + 1,
                                              diameter, diameter);
    if (!region) return;
    // SetWindowRgn sends window-position messages synchronously. Avoid
    // reentering before the successful region's dimensions have been recorded.
    applying_ = true;
    if (api_.set_region(window, region, TRUE)) {
      region_applied_ = true;
      width_ = width;
      height_ = height;
      dpi_ = dpi;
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
  UINT dpi_ = 0;
  bool alpha_ = false;
};

#endif  // RUNNER_WINDOW_CORNER_POLICY_H_
