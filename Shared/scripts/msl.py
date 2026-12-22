"""Metal source for the modules' generators."""

import struct


# Before a kernel's name; see Kernels.h.
KERNEL = "[[max_total_threads_per_threadgroup(shared::group_limit)]] kernel void"


def to_half(value):
    """The half nearest to `value`."""
    return struct.unpack("e", struct.pack("e", value))[0]


def half(value):
    """The shortest literal of the half nearest to `value`."""
    rounded = to_half(value)
    text = next(text for text in (f"{rounded:.{digits}g}" for digits in range(1, 9))
                if to_half(float(text)) == rounded)
    return f"{text}h" if "." in text or "e" in text else f"{text}.0h"


def halves(values):
    return ", ".join(half(value) for value in values)


def function(name, parameters, body):
    separator = ",\n" + " " * (len(name) + 1)
    lines = "\n".join(f"    {line}" for line in body)
    return f"{name}({separator.join(parameters)}) {{\n{lines}\n}}\n"
