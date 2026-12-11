"""HollaMuse owns mobile sessions. Firebase supplies the recording data owner."""
import asyncio
import logging
import os
from urllib.parse import quote, urlsplit

import httpx
from fastapi import HTTPException
from firebase_admin.auth import RevokedIdTokenError
from utils.executors import critical_executor, run_blocking

_client = httpx.Client(timeout=5, trust_env=False)
logger = logging.getLogger(__name__)


def authority():
    origin = os.environ.get("HOLLAMUSE_AUTH_ORIGIN", "").rstrip("/")
    uri = urlsplit(origin)
    local = uri.hostname in {"localhost", "127.0.0.1", "::1"} and os.getenv("FIREBASE_AUTH_EMULATOR_HOST")
    if (
        not uri.hostname
        or uri.username
        or uri.password
        or uri.path
        or uri.query
        or uri.fragment
        or (uri.scheme != "https" and not (local and uri.scheme == "http"))
    ):
        raise HTTPException(503, "账号服务地址尚未配置")
    return origin + "/api/auth"


def _account_request(method: str, path: str, authorization: str) -> httpx.Response:
    try:
        return _client.request(method, authority() + path, headers={"Authorization": authorization})
    except httpx.RequestError as error:
        logger.warning("HollaMuse account request failed: %s", type(error).__name__)
        raise HTTPException(503, "账号服务暂时无法连接") from error


def get_mobile_identity(authorization: str) -> httpx.Response:
    response = _account_request("GET", "/mobile/identity", authorization)
    if response.status_code in (401, 403):
        raise HTTPException(response.status_code, "请重新登录 HollaMuse")
    if response.status_code != 200:
        logger.warning("HollaMuse mobile identity returned HTTP %s", response.status_code)
        raise HTTPException(503, "账号服务暂时不可用")
    return response


def service_request(method, path):
    secret = os.getenv("HOLLAMUSE_OMI_SERVICE_SECRET")
    if not secret:
        raise HTTPException(503, "账号服务连接尚未配置")
    response = _account_request(method, path, "Bearer " + secret)
    if response.status_code == 401:
        raise RevokedIdTokenError("HollaMuse session expired or revoked")
    if not response.is_success:
        logger.warning("HollaMuse internal account request returned HTTP %s", response.status_code)
        raise HTTPException(503, "账号服务暂时不可用")
    return response


def check_session(uid, sid):
    if not isinstance(sid, str) or not sid:
        raise RevokedIdTokenError("Missing HollaMuse session")
    path = "/internal/omi/accounts/" + quote(uid[3:], safe="") + "/sessions/" + quote(sid, safe="")
    service_request("GET", path)


def erase_account(uid):
    service_request("DELETE", "/internal/omi/accounts/" + quote(uid[3:], safe=""))


def disable_account(uid):
    service_request("PUT", "/internal/omi/accounts/" + quote(uid[3:], safe="") + "/disable")


class HollaMuseWebSocketMiddleware:
    """Recheck accepted mobile sockets against the authoritative login session."""

    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if scope["type"] != "websocket":
            return await self.app(scope, receive, send)
        accepted = asyncio.Event()
        closed = False

        async def tracked_send(message):
            nonlocal closed
            if closed:
                return
            if message["type"] == "websocket.close":
                closed = True
            await send(message)
            if message["type"] == "websocket.accept":
                accepted.set()

        async def watch():
            await accepted.wait()
            try:
                while True:
                    await asyncio.sleep(30)
                    identity = scope.get("state", {}).get("hollamuse_session")
                    if identity is not None:
                        await run_blocking(critical_executor, check_session, *identity)
            except RevokedIdTokenError:
                await tracked_send({"type": "websocket.close", "code": 4004, "reason": "Login session revoked"})
            except Exception:
                await tracked_send({"type": "websocket.close", "code": 1013, "reason": "Account service unavailable"})

        application = asyncio.create_task(self.app(scope, receive, tracked_send))
        watcher = asyncio.create_task(watch())
        try:
            done, _ = await asyncio.wait((application, watcher), return_when=asyncio.FIRST_COMPLETED)
            if watcher in done and application not in done:
                # Give capture handlers time to observe the disconnect and flush the owner-bound audio.
                await asyncio.wait_for(asyncio.shield(application), timeout=5)
            else:
                await application
        except asyncio.TimeoutError:
            if not closed:
                raise
        finally:
            application.cancel()
            watcher.cancel()
            await asyncio.gather(application, watcher, return_exceptions=True)
