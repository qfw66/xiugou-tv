#ifndef RUNNER_WINDOW_CLIENT_GEOMETRY_H_
#define RUNNER_WINDOW_CLIENT_GEOMETRY_H_

#include <windows.h>

// Compute the client area for the runner's hidden-caption window using the
// current system frame metrics. The proposed client rectangle is deliberately
// not used as a signature: window_manager's fixed margins are not DPI-aware.
inline bool CalculateHiddenCaptionClientRect(
    const RECT& window, const RECT& work_area, bool maximized,
    bool extend_client, int border_x, int border_y, RECT* client) {
  if (client == nullptr || window.left >= window.right ||
      window.top >= window.bottom || border_x < 0 || border_y < 0) {
    return false;
  }

  RECT adjusted{};
  if (maximized) {
    if (work_area.left >= work_area.right || work_area.top >= work_area.bottom) {
      return false;
    }
    adjusted = work_area;
  } else if (extend_client) {
    adjusted = window;
  } else {
    const LONG width = window.right - window.left;
    const LONG height = window.bottom - window.top;
    if (2LL * border_x >= width || 2LL * border_y >= height) return false;
    adjusted = RECT{window.left + border_x, window.top + border_y,
                    window.right - border_x, window.bottom - border_y};
  }

  if (adjusted.left >= adjusted.right || adjusted.top >= adjusted.bottom) {
    return false;
  }
  *client = adjusted;
  return true;
}

inline bool IsHiddenCaptionPluginResult(bool has_result, LRESULT result,
                                        LONG_PTR style) {
  return has_result && result == 0 && (style & WS_CAPTION) != 0;
}

inline LRESULT HiddenCaptionResizeHit(const RECT& window, const POINT& point,
                                     int border_x, int border_y) {
  if (border_x <= 0 || border_y <= 0 || point.x < window.left ||
      point.x >= window.right || point.y < window.top || point.y >= window.bottom) {
    return HTCLIENT;
  }
  const bool left = point.x < window.left + border_x;
  const bool right = point.x >= window.right - border_x;
  const bool top = point.y < window.top + border_y;
  const bool bottom = point.y >= window.bottom - border_y;
  if (top) return left ? HTTOPLEFT : (right ? HTTOPRIGHT : HTTOP);
  if (bottom) return left ? HTBOTTOMLEFT : (right ? HTBOTTOMRIGHT : HTBOTTOM);
  if (left) return HTLEFT;
  if (right) return HTRIGHT;
  return HTCLIENT;
}

#endif  // RUNNER_WINDOW_CLIENT_GEOMETRY_H_
