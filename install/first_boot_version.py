"""Version first-boot evidence using the actual implementation bytes."""

import hashlib
from pathlib import Path


def code_digest(*modules):
    digest = hashlib.sha256(b"insta-nix-first-boot-code-v1\0")
    directory = Path(__file__).resolve().parent
    for name in modules:
        data = (directory / name).read_bytes()
        encoded = name.encode("ascii")
        digest.update(len(encoded).to_bytes(4, "big"))
        digest.update(encoded)
        digest.update(len(data).to_bytes(8, "big"))
        digest.update(data)
    return digest.digest()
