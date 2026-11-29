"""Cross-platform file locking for JSON operations.

Provides three primitives:
  1. atomic_create_json(path, data) — O_EXCL create-or-fail
  2. atomic_write_json(path, data) — write via tmp + os.replace
  3. locked_json_update(path, fn) — read-modify-write under mkdir lock

All primitives work on POSIX, Windows, and MINGW (Git Bash).
"""

import errno
import json
import os
import random
import time

__all__ = [
    "LockError",
    "atomic_create_json",
    "atomic_write_json",
    "locked_json_update",
    "acquire_lock",
    "release_lock",
]

LOCK_TIMEOUT = 10.0
LOCK_POLL = 0.02
LOCK_JITTER = 0.03
STALE_LOCK_AGE = 30


class LockError(Exception):
    pass


def _lock_path(filepath):
    return filepath + ".lock"


def acquire_lock(filepath, timeout=LOCK_TIMEOUT):
    """Acquire a directory-based lock on filepath. Returns lock dir path."""
    lock = _lock_path(filepath)
    deadline = time.monotonic() + timeout
    while True:
        try:
            os.mkdir(lock)
            return lock
        except OSError as e:
            if e.errno != errno.EEXIST:
                raise
            if time.monotonic() >= deadline:
                # Stale lock: if lock dir older than STALE_LOCK_AGE, break it
                try:
                    age = time.time() - os.path.getmtime(lock)
                    if age > STALE_LOCK_AGE:
                        os.rmdir(lock)
                        continue
                except OSError:
                    pass
                raise LockError(
                    f"Could not acquire lock on {filepath} within {timeout}s"
                )
            time.sleep(LOCK_POLL + random.random() * LOCK_JITTER)


def release_lock(filepath):
    """Release a directory-based lock on filepath."""
    lock = _lock_path(filepath)
    try:
        os.rmdir(lock)
    except OSError:
        pass


def atomic_write_json(filepath, data):
    """Write JSON atomically: write to .tmp then os.replace."""
    tmp = filepath + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)
        f.write("\n")
    os.replace(tmp, filepath)


def atomic_create_json(filepath, data):
    """Create a JSON file only if it does not exist (O_EXCL).

    Returns True on success. Raises FileExistsError if file exists.
    """
    fd = os.open(filepath, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o644)
    try:
        content = json.dumps(data, ensure_ascii=False, indent=2) + "\n"
        os.write(fd, content.encode("utf-8"))
    finally:
        os.close(fd)
    return True


def locked_json_update(filepath, update_fn, timeout=LOCK_TIMEOUT):
    """Read a JSON file, apply update_fn(data), write back atomically.

    The update_fn receives the parsed dict and can modify it in-place.
    Its return value is passed through as this function's return value.
    The file is held under a mkdir-based lock during the entire operation.
    """
    acquire_lock(filepath, timeout)
    try:
        with open(filepath, "r", encoding="utf-8") as f:
            data = json.load(f)
        result = update_fn(data)
        atomic_write_json(filepath, data)
        return result
    finally:
        release_lock(filepath)


def next_seq_id(directory, prefix, suffix=".json", fmt="{prefix}{seq:03d}"):
    """Generate the next sequential ID using O_EXCL to prevent collisions.

    Scans directory for existing files matching prefix, calculates max+1,
    then tries to create the file atomically. Retries on collision.

    Args:
        directory: path to the directory containing the files
        prefix: e.g. "WR-20261127-" or "ALT-20261127-"
        suffix: file extension (default ".json")
        fmt: format string with {prefix} and {seq} placeholders

    Returns:
        (generated_id, filepath) tuple
    """
    import glob as _glob

    os.makedirs(directory, exist_ok=True)

    # Find current max sequence number
    pattern = os.path.join(directory, prefix + "*" + suffix)
    max_seq = 0
    for fpath in _glob.glob(pattern):
        basename = os.path.basename(fpath).replace(suffix, "")
        num_str = basename[len(prefix):]
        try:
            n = int(num_str)
            if n > max_seq:
                max_seq = n
        except ValueError:
            continue

    seq = max_seq + 1
    # Retry loop: try to create with O_EXCL, increment on collision
    for _ in range(100):
        generated_id = fmt.format(prefix=prefix, seq=seq)
        filepath = os.path.join(directory, generated_id + suffix)
        try:
            # O_EXCL: fail if file exists — atomic check-and-create
            fd = os.open(filepath, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o644)
            os.close(fd)
            return generated_id, filepath
        except FileExistsError:
            seq += 1
            continue
    raise LockError(f"Could not allocate ID after 100 retries in {directory}")
