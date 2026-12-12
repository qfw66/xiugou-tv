"""Companion's process policy and immutable per-exchange HTTP routing."""

import ipaddress
import os
import urllib.parse
import urllib.request

_PROXY_ENV = {"http_proxy", "https_proxy", "all_proxy", "no_proxy"}
_INHERITED = {key: value for key, value in os.environ.items() if key.lower() in _PROXY_ENV}
_POLICY = ("legacy", None, None)


def _parse_endpoint(value):
    if not value:
        return None
    parsed = urllib.parse.urlsplit(value)
    if (parsed.scheme != "http" or not parsed.hostname or parsed.username is not None
            or parsed.password is not None or not 1 <= (parsed.port or 0) <= 65535
            or parsed.path not in ("", "/") or parsed.query or parsed.fragment):
        raise ValueError("invalid outbound HTTP proxy")
    return parsed


def apply_policy(value):
    global _POLICY
    mode = value["mode"]
    if mode not in ("legacy", "direct", "system", "manual"):
        raise ValueError("invalid outbound proxy mode")
    http, https = _parse_endpoint(value["http"]), _parse_endpoint(value["https"])
    if mode == "manual" and (http is None or https is None):
        raise ValueError("missing outbound HTTP proxy")
    policy = (mode, http, https)
    if policy == _POLICY:
        return
    for key in tuple(os.environ):
        if key.lower() in _PROXY_ENV:
            del os.environ[key]
    if mode == "legacy":
        os.environ.update(_INHERITED)
    else:
        if mode != "direct":
            if http is not None:
                os.environ["http_proxy"] = http.geturl()
            if https is not None:
                os.environ["https_proxy"] = https.geturl()
        os.environ["no_proxy"] = "localhost,127.0.0.1,::1"
    _POLICY = policy


def snapshot():
    return _POLICY


def _loopback(host):
    host = (host or "").lower().rstrip(".")
    if host == "localhost" or host.endswith(".localhost"):
        return True
    try:
        address = ipaddress.ip_address(host)
        return (getattr(address, "ipv4_mapped", None) or address).is_loopback
    except ValueError:
        return False


def endpoint_for(parsed, policy):
    mode, http, https = policy
    if mode in ("legacy", "direct") or _loopback(parsed.hostname):
        return None
    return https if parsed.scheme == "https" else http


class _PolicyHandler(urllib.request.ProxyHandler):
    def __init__(self, policy):
        super().__init__({})
        self._policy = policy

    def http_open(self, request):
        endpoint = endpoint_for(urllib.parse.urlsplit(request.full_url), self._policy)
        if endpoint is not None:
            request.set_proxy(endpoint.netloc, "http")

    https_open = http_open


def urllib_proxy_handler(*, legacy_direct=False):
    policy = snapshot()
    if policy[0] == "legacy":
        return urllib.request.ProxyHandler({}) if legacy_direct else None
    return _PolicyHandler(policy)
