"""Admin bootstrap, login, session issuing and token authentication."""

import secrets
import uuid
from collections.abc import Callable
from datetime import UTC, datetime, timedelta

from sqlalchemy import delete, select
from sqlalchemy.ext.asyncio import AsyncSession

from tefteri.auth.passwords import hash_password, verify_password
from tefteri.auth.throttle import LoginThrottle
from tefteri.db.models.api_key import ApiKey
from tefteri.db.models.user import AuthSession, User
from tefteri.security.tokens import API_KEY_PREFIX as API_KEY_PREFIX
from tefteri.security.tokens import digest_token as _digest


class InvalidCredentials(Exception):
    """Username or password is wrong, or the account is disabled."""


# Verified against when the user does not exist, so timing does not reveal valid usernames.
_DUMMY_HASH = hash_password("tefteri-dummy")


class AuthService:
    """Authentication use cases working on a caller-provided database session."""

    def __init__(
        self,
        throttle: LoginThrottle,
        session_lifetime_seconds: int,
        clock: Callable[[], datetime] = lambda: datetime.now(UTC),
        remember_lifetime_seconds: int | None = None,
    ) -> None:
        """Configure throttling, session lifetimes and the clock.

        ``remember_lifetime_seconds`` is the longer lifetime for "stay signed in" logins; when
        it is ``None`` such logins get the normal lifetime.
        """
        self._throttle = throttle
        self._lifetime = timedelta(seconds=session_lifetime_seconds)
        self._remember_lifetime = (
            timedelta(seconds=remember_lifetime_seconds)
            if remember_lifetime_seconds is not None
            else self._lifetime
        )
        self._clock = clock

    async def bootstrap_admin(self, db: AsyncSession, username: str, password_hash: str) -> User:
        """Create the admin user at startup, or apply a new hash from the configuration.

        The configured hash replaces the password only when the configured hash itself is new.
        A password that the administrator set in tefteri stays after a restart.
        """
        user = (
            await db.execute(select(User).where(User.username == username))
        ).scalar_one_or_none()
        if user is None:
            user = User(username=username, password_hash=password_hash, is_admin=True)
            db.add(user)
        else:
            if user.config_password_hash != password_hash:
                user.password_hash = password_hash
            user.is_admin = True
            user.disabled = False
        user.config_password_hash = password_hash
        await db.flush()
        return user

    async def login(
        self, db: AsyncSession, username: str, password: str, remember: bool = False
    ) -> tuple[str, datetime]:
        """Verify credentials and return ``(token, expires_at)``.

        ``remember`` gives the session the longer "stay signed in" lifetime.

        Raises:
            Throttled: too many recent failures for this username.
            InvalidCredentials: bad username/password or disabled account.
        """
        key = username.lower()
        self._throttle.check(key)
        user = (
            await db.execute(select(User).where(User.username == username))
        ).scalar_one_or_none()
        ok = verify_password(
            user.password_hash if user and user.password_hash else _DUMMY_HASH, password
        )
        if user is None or user.password_hash is None or user.disabled or not ok:
            self._throttle.record_failure(key)
            raise InvalidCredentials
        self._throttle.record_success(key)
        return await self.issue_session(db, user, remember=remember)

    async def issue_session(
        self, db: AsyncSession, user: User, remember: bool = False
    ) -> tuple[str, datetime]:
        """Create a session for ``user``."""
        token = secrets.token_urlsafe(32)
        lifetime = self._remember_lifetime if remember else self._lifetime
        expires = self._clock() + lifetime
        db.add(
            AuthSession(
                user_id=user.id,
                token_hash=_digest(token),
                expires_at=expires,
                lifetime_seconds=int(lifetime.total_seconds()),
            )
        )
        await db.flush()
        return token, expires

    async def authenticate(self, db: AsyncSession, token: str) -> User | None:
        """Return the user for a valid, unexpired token; ``None`` otherwise."""
        row = (
            await db.execute(select(AuthSession).where(AuthSession.token_hash == _digest(token)))
        ).scalar_one_or_none()
        if row is None:
            return None
        expires = row.expires_at if row.expires_at.tzinfo else row.expires_at.replace(tzinfo=UTC)
        if expires <= self._clock():
            await db.delete(row)
            await db.flush()
            return None
        user = await db.get(User, row.user_id)
        if user is None or user.disabled:
            return None
        return user

    async def renew(self, db: AsyncSession, token: str) -> datetime | None:
        """Extend a valid session that is past half of its lifetime; return the new expiry.

        A session that is in use stays signed in: each use that comes after half of the
        lifetime has passed moves the end to one full lifetime from now. Returns ``None`` when
        nothing changed. Checking the half-way point keeps this to about two writes per
        lifetime instead of one per request.
        """
        row = (
            await db.execute(select(AuthSession).where(AuthSession.token_hash == _digest(token)))
        ).scalar_one_or_none()
        if row is None or row.lifetime_seconds is None:
            return None
        lifetime = timedelta(seconds=row.lifetime_seconds)
        expires = row.expires_at if row.expires_at.tzinfo else row.expires_at.replace(tzinfo=UTC)
        now = self._clock()
        if expires - now >= lifetime / 2:
            return None
        row.expires_at = now + lifetime
        await db.flush()
        return row.expires_at

    # -- API keys -------------------------------------------------------------------------

    _KEY_USED_EVERY = timedelta(minutes=1)
    """A key that is in use gets its last-used time written at most this often."""

    async def create_api_key(self, db: AsyncSession, user: User, name: str) -> tuple[ApiKey, str]:
        """Make a key for ``user`` and return its row and the key itself.

        The key is returned only here. Only its digest is stored.
        """
        key = API_KEY_PREFIX + secrets.token_urlsafe(32)
        row = ApiKey(
            user_id=user.id,
            name=name.strip(),
            prefix=key[: len(API_KEY_PREFIX) + 6],
            token_hash=_digest(key),
        )
        db.add(row)
        await db.flush()
        return row, key

    async def list_api_keys(self, db: AsyncSession, user_id: uuid.UUID) -> list[ApiKey]:
        """Return the keys of a user, the newest first."""
        return list(
            (
                await db.execute(
                    select(ApiKey)
                    .where(ApiKey.user_id == user_id)
                    .order_by(ApiKey.created_at.desc(), ApiKey.id)
                )
            ).scalars()
        )

    async def revoke_api_key(self, db: AsyncSession, user_id: uuid.UUID, key_id: uuid.UUID) -> bool:
        """Delete a key of the user. Returns ``False`` when the user has no such key."""
        row = await db.get(ApiKey, key_id)
        if row is None or row.user_id != user_id:
            return False
        await db.delete(row)
        await db.flush()
        return True

    async def authenticate_api_key(self, db: AsyncSession, key: str) -> User | None:
        """Return the user of a valid API key; ``None`` otherwise."""
        row = (
            await db.execute(select(ApiKey).where(ApiKey.token_hash == _digest(key)))
        ).scalar_one_or_none()
        if row is None:
            return None
        user = await db.get(User, row.user_id)
        if user is None or user.disabled:
            return None
        now = self._clock()
        used = row.last_used_at
        if used is not None and used.tzinfo is None:
            used = used.replace(tzinfo=UTC)
        if used is None or now - used >= self._KEY_USED_EVERY:
            row.last_used_at = now
            await db.flush()
        return user

    async def logout(self, db: AsyncSession, token: str) -> None:
        """Invalidate a token."""
        await db.execute(delete(AuthSession).where(AuthSession.token_hash == _digest(token)))

    async def change_password(
        self, db: AsyncSession, user: User, current: str, new_hash: str, keep_token: str
    ) -> None:
        """Set a new password after checking the current one; other sessions are ended.

        Raises:
            InvalidCredentials: the current password is wrong.
        """
        if user.password_hash is None or not verify_password(user.password_hash, current):
            raise InvalidCredentials
        user.password_hash = new_hash
        await db.execute(
            delete(AuthSession).where(
                AuthSession.user_id == user.id, AuthSession.token_hash != _digest(keep_token)
            )
        )
        await db.flush()
