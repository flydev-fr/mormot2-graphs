"""Reference values for TTestTree.Fingerprints (runmark.py algorithm, POSIX paths)."""
import hashlib
from pathlib import PurePosixPath

TREE = {"a.txt": b"hello", "a/b.txt": b"\x00\x01\xff", "d\u00e9j\u00e0.md": b""}


def digest(tree, prompt=None):
    h = hashlib.sha1()
    if prompt is not None:
        h.update(b"prompt\0" + prompt.encode() + b"\0")
    for p in sorted(tree, key=lambda x: PurePosixPath(x).parts):
        h.update(p.encode() + b"\0" + tree[p] + b"\0")
    return h.hexdigest()[:16]


print("EMPTY", digest({}))
print("TREE", digest(TREE))
print("PROMPT", digest({}, "do it"))
print("INPUTS", digest(TREE, "do it"))
