"""Secrets sealed with AES-256-GCM under a rotating list of keys.

A sealed value is ``key id (8 bytes) | nonce (12) | ciphertext``; the key id
is a prefix of the key's SHA-256, so keys need no names. The first key of a
:class:`Keyring` seals, any key opens, which allows rotation: a new key is
put first and an old one is removed once nothing sealed with it is left.
The associated data binds a sealed value to its row, so it cannot be moved
to another one.
"""

import hashlib
import secrets
from collections.abc import Sequence

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

_KEY_ID_SIZE = 8
_NONCE_SIZE = 12


class SealedValueUnreadableError(Exception):
    """A sealed value cannot be opened: its key left the keyring or it was
    altered or moved to another row."""


class Keyring:
    """AES-256-GCM keys; the first one seals, all of them open."""

    def __init__(self, keys: Sequence[bytes]) -> None:
        if not keys:
            msg = "a keyring needs at least one key"
            raise ValueError(msg)
        self._sealing = self._key_id(keys[0])
        self._keys = {self._key_id(key): AESGCM(key) for key in keys}

    @staticmethod
    def _key_id(key: bytes) -> bytes:
        return hashlib.sha256(key).digest()[:_KEY_ID_SIZE]

    def seal(self, plaintext: bytes, associated_data: bytes) -> bytes:
        nonce = secrets.token_bytes(_NONCE_SIZE)
        ciphertext = self._keys[self._sealing].encrypt(
            nonce, plaintext, associated_data
        )
        return self._sealing + nonce + ciphertext

    def open(self, sealed: bytes, associated_data: bytes) -> bytes:
        cipher = self._keys.get(sealed[:_KEY_ID_SIZE])
        if cipher is None:
            raise SealedValueUnreadableError
        nonce = sealed[_KEY_ID_SIZE : _KEY_ID_SIZE + _NONCE_SIZE]
        try:
            return cipher.decrypt(
                nonce, sealed[_KEY_ID_SIZE + _NONCE_SIZE :], associated_data
            )
        except InvalidTag:
            raise SealedValueUnreadableError from None
