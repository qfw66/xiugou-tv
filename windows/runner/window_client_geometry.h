#ifndef RUNNER_WINDOW_CLIENT_GEOMETRY_H_
#define RUNNER_WINDOW_CLIENT_GEOMETRY_H_

#include <windows.h>

// Normalize only window_manager's hidden-caption rectangle. Native captions,
// frameless windows and other plugin policies keep their own client geometry.
inline bool NormalizeHiddenCaptionClientRect(
    const RECT& window, const RECT& system_client, bool maximized,
    bool outline_hidden, RECT* client) {
  if (client == nullptr || client->left != window.left + 8 ||
      client->right != window.right - 8 ||
      client->bottom != window.bottom - 8 ||
      (maximized ? client->top != window.top + 8
                 : (client->top != window.top &&
                    client->top != window.top + 1))) {
    return false;
  }

  // DefWindowProc supplies physical-pixel borders for the current DPI/style.
  // Its caption height is intentionally excluded from our custom title bar.
  const LONG bottom_border = window.bottom - system_client.bottom;
  if (system_client.left < window.left ||
      system_client.right > window.right || bottom_border < 0 ||
      system_client.left >= system_client.right ||
      system_client.bottom <= window.top) {
    return false;
  }
  RECT adjusted = *client;
  if (maximized) {
    adjusted.left = system_client.left;
    adjusted.right = system_client.right;
    adjusted.bottom = system_client.bottom;
    adjusted.top = window.top + bottom_border;
  } else if (outline_hidden) {
    // Hidden DWM outlines still leave an accent-filled nonclient band unless
    // the restored client covers the whole frame. Resize hits are handled by
    // the host without reserving visible pixels outside the Flutter view.
    adjusted = window;
  }
  if (adjusted.top >= adjusted.bottom) return false;
  *client = adjusted;
  return true;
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
