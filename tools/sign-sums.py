#!/usr/bin/env python3
"""Sign a SHA256SUMS.txt file with an Ed25519 release signing key.

Reads the private key from the BUNGUR_RELEASE_SIGNING_KEY environment variable,
formatted as standard base64 of the raw 32-byte Ed25519 seed (44 ASCII characters,
optional trailing newline).

Writes the standard base64 encoding of the 64-byte Ed25519 signature to the
output path (default: <input>.sig).
"""

import base64
import os
import subprocess
import sys
import tempfile


def decode_seed(raw_env: str) -> bytes:
    cleaned = "".join(raw_env.split())
    try:
        seed = base64.b64decode(cleaned, validate=True)
    except Exception as exc:
        raise SystemExit(f"sign-sums: invalid base64 in BUNGUR_RELEASE_SIGNING_KEY: {exc}")
    if len(seed) != 32:
        raise SystemExit(f"sign-sums: expected 32-byte Ed25519 seed, got {len(seed)} bytes")
    return seed


def sign_with_cryptography(seed: bytes, data: bytes) -> bytes:
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

    key = Ed25519PrivateKey.from_private_bytes(seed)
    return key.sign(data)


def sign_with_openssl(seed: bytes, input_path: str) -> bytes:
    # RFC 8410 PKCS#8 DER prefix for a 32-byte Ed25519 private key seed.
    pkcs8_der = bytes.fromhex("302e020100300506032b657004220420") + seed
    fd, key_path = tempfile.mkstemp(prefix="bungur-sign-", suffix=".der")
    try:
        os.chmod(key_path, 0o600)
        with os.fdopen(fd, "wb") as f:
            f.write(pkcs8_der)
        res = subprocess.run(
            ["openssl", "pkeyutl", "-sign", "-rawin", "-inkey", key_path, "-keyform", "DER", "-in", input_path],
            check=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        return res.stdout
    finally:
        try:
            os.unlink(key_path)
        except OSError:
            pass


def main() -> int:
    if len(sys.argv) < 2 or len(sys.argv) > 3:
        sys.stderr.write("usage: sign-sums.py <SHA256SUMS.txt> [SHA256SUMS.txt.sig]\n")
        return 2
    in_path = sys.argv[1]
    out_path = sys.argv[2] if len(sys.argv) == 3 else f"{in_path}.sig"

    raw_key = os.environ.get("BUNGUR_RELEASE_SIGNING_KEY", "")
    if not raw_key.strip():
        sys.stderr.write("sign-sums: BUNGUR_RELEASE_SIGNING_KEY is not set\n")
        return 1

    seed = decode_seed(raw_key)
    with open(in_path, "rb") as f:
        data = f.read()

    try:
        sig = sign_with_cryptography(seed, data)
    except ImportError:
        sig = sign_with_openssl(seed, in_path)

    if len(sig) != 64:
        sys.stderr.write(f"sign-sums: expected 64-byte signature, got {len(sig)} bytes\n")
        return 1

    with open(out_path, "w", encoding="ascii") as f:
        f.write(base64.b64encode(sig).decode("ascii") + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
