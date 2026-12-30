#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.12"
# dependencies = ["torch==2.16.0", "numpy", "tqdm"]
# ///
"""Writes the references the tests compare with: DistilDRBA run by PyTorch on the CPU, in single precision.

  scripts/make-goldens.py

Writes goldens/ (not committed), raw and little-endian, and cases.json, which says what there is. The sources are frames
of the demo video of DRBA. Needs uv and ffmpeg (Homebrew).

- network-*: 4:4:4 in full range, where the module's merge on the planes equals DistilDRBA's on R'G'B'. What each block
  returns (float32: flow, mask, and features, pixel by pixel), and the output's R'G'B' (uint16).
- plane-*: other layouts, which DistilDRBA does not read: its network on the small pictures as the module defines them,
  and the merge of the planes as they are stored (float32, from 0 to 1 as Metal reads the samples).
- cuts: a stream of small frames with real cuts, a dissolve, a fade, and flashes, and `check_scene`'s SSIM of each two.
"""

import json
import subprocess
import sys

import numpy
import torch
import torch.nn.functional as F

import drba
import mpv_glsl

GOLDENS = drba.ROOT / "goldens"
VIDEO_COMMIT = "d93e9128f4859df702d08aa9e860f1ea4691f483"
VIDEO = {"assert/demo.mp4": "6e7b9f561f1476455ea69f5100b8107039fb5231606139f6d5e02b32570eecad"}
# The right side, RIFE's interpolation from 24 to 72 fps above DRBA's: every third frame is the source's.
CROP = "crop=1920:1080:520:0"
FRAME_STEP = 3
# Three frames of a walk, with the camera moving along, and three around a turn of a head.
WALK, TURN = 300, 666

KR, KB = 0.2126, 0.0722


def load_model():
    files = drba.fetch(drba.WEIGHTS | drba.MODEL)
    sys.path.insert(0, str(drba.CACHE))
    from models.drba.distilDRBA_v2_lite import IFNet
    from models.pytorch_msssim import ssim_matlab

    model = IFNet().eval()
    model.load_state_dict(torch.load(files["weights/v2_lite.pkl"], map_location="cpu", weights_only=True))
    return model, ssim_matlab


def decode(first, count, size, step=FRAME_STEP):
    """Frames of the video as planes Y', Cb, Cr of 8 bits, 4:4:4 in full range."""
    video = mpv_glsl.fetch(drba.ROOT / f"tmp/drba-{VIDEO_COMMIT[:7]}", f"https://raw.githubusercontent.com/routineLife1/DRBA/{VIDEO_COMMIT}/", VIDEO)["assert/demo.mp4"]
    width, height = size
    filters = (f"select='gte(n,{first})*not(mod(n-{first},{step}))',{CROP},"
               f"scale={width}:{height}:flags=area:out_color_matrix=bt709:out_range=full,format=yuv444p")
    data = subprocess.run(["ffmpeg", "-v", "error", "-i", video, "-vf", filters, "-fps_mode", "passthrough", "-frames:v", str(count),
                           "-f", "rawvideo", "-pix_fmt", "yuv444p", "-"], capture_output=True, check=True).stdout
    return numpy.frombuffer(data, numpy.uint8).reshape(-1, 3, height, width)


def to_rgb(values):
    """[Y' from 0 to 1, Cb and Cr from -0.5 to 0.5] of BT.709."""
    y, cb, cr = values
    red, blue = y + 2 * (1 - KR) * cr, y + 2 * (1 - KB) * cb
    return torch.stack([red, (y - KR * red - KB * blue) / (1 - KR - KB), blue])


def write(name, values):
    (GOLDENS / name).write_bytes(numpy.ascontiguousarray(values).tobytes())


def pixels(tensor):
    """Channels last."""
    return tensor[0].permute(1, 2, 0).numpy()


def pad(picture, multiple):
    height, width = picture.shape[-2:]
    return F.pad(picture, (0, -width % multiple, 0, -height % multiple), mode="replicate")


# MARK: Network

def network_cases(model):
    """DistilDRBA itself."""
    times = [0.5, 0.6, 0.8, 1.2, 1.4]
    for name, first, size, scale, times in (
        ("1080p", WALK, (1920, 1080), 1, times),
        ("turn", TURN, (1920, 1080), 1, [0.6]),
        ("half", WALK, (1920, 1080), 0.5, [0.6, 1.4]),
        ("padded", WALK, (1000, 562), 1, [0.6, 1.4]),
        ("odd", TURN, (339, 201), 1, [0.8]),
    ):
        # As 10 bits, so that rounding the output hides less.
        source = decode(first, 3, size).astype("<u2") * 4
        write(f"network-{name}.planes", source << 6)
        frames = []
        for planes in source:
            values = torch.from_numpy(planes.astype(numpy.float32))
            values[1:] -= 512
            frames.append(pad(to_rgb(values / 1023)[None], int(64 / scale)))
        for time in times:
            blocks = []
            hooks = [block.register_forward_hook(lambda _, __, output: blocks.append(torch.cat(output, 1)))
                     for block in (model.block0, model.block1, model.block2)]
            output = model(*frames, timestep=time, scale_list=[16 / scale, 8 / scale, 4 / scale])[0]
            for hook in hooks:
                hook.remove()
            case = f"network-{name}-{time}"
            for index, block in enumerate(blocks):
                write(f"{case}.block{index}", pixels(block))
            # The tests' own reference of the other layouts, on this one.
            pictures = [[F.interpolate(frame, scale_factor=scale / divisor, mode="bilinear") for divisor in (16, 8, 4)] for frame in frames]
            flow, mask = network(model, pictures, time)
            assert torch.equal(torch.cat([flow, mask], 1), blocks[2][:, :5]), case
            write(f"{case}.rgb48", (output[..., :size[1], :size[0]].clamp(0, 1) * 65535).round().to(torch.int32).numpy()[0].transpose(1, 2, 0).astype("<u2"))
            yield {"id": case, "source": f"network-{name}", "width": size[0], "height": size[1], "scale": scale, "time": time}


# MARK: Planes

def network(model, pictures, time):
    """DistilDRBA's `forward` from the frames' pictures at each level on, up to the last block's flow and mask."""
    from models.drba.warplayer import warp

    def resized(tensor, scale):
        return tensor if scale == 1 else F.interpolate(tensor, scale_factor=scale, mode="bilinear", align_corners=False)

    features = [model.encode(levels[2]) for levels in pictures]
    outer = 0 if time < 1 else 2
    flow = None
    for level, block in enumerate((model.block0, model.block1, model.block2)):
        small = [resized(feature, (0.25, 0.5, 1)[level]) for feature in features]
        frames = [levels[level] for levels in pictures]
        clock = torch.full_like(frames[0][:, :1], time)
        if flow is None:
            flow, mask, feature = block(torch.cat((*frames, *small, clock), 1))
        else:
            flow, mask, feature = resized(flow, 2) * 2, resized(mask, 2), resized(feature, 2)
            near, far = flow[:, :2], flow[:, 2:]
            flow, mask, feature = block(torch.cat((
                *frames, *small, warp(frames[1], near), warp(frames[outer], far), warp(small[1], near), warp(small[outer], far),
                clock, mask, feature,
            ), 1), flow)
    return flow, mask


def sample(plane, x, y):
    """Bilinear, with repeated edges; pixel n is from n to n + 1."""
    height, width = plane.shape
    x, y = (x - 0.5).clamp(0, width - 1), (y - 0.5).clamp(0, height - 1)
    left, top = x.floor().long(), y.floor().long()
    right, bottom = (left + 1).clamp(max=width - 1), (top + 1).clamp(max=height - 1)
    x, y = x - left, y - top
    return ((plane[top, left] * (1 - x) + plane[top, right] * x) * (1 - y)
            + (plane[bottom, left] * (1 - x) + plane[bottom, right] * x) * y)


def grid(width, height):
    y, x = torch.meshgrid(torch.arange(height, dtype=torch.float64) + 0.5, torch.arange(width, dtype=torch.float64) + 0.5, indexing="ij")
    return x, y


def plane_cases(model):
    """`shift`: of a sample in its 16 bits. `offset`: of a chroma sample from the middle of its luma pixels (H.273)."""
    for name, first, size, bits, shift, subsampling, chroma_location, time in (
        ("nv12", WALK, (1280, 720), 8, 0, (2, 2), 0, 0.6),
        ("p010", WALK, (1920, 1080), 10, 6, (2, 2), 2, 1.4),
        ("p210", TURN, (1000, 562), 10, 6, (2, 1), 0, 0.8),
        ("yuv420p10", TURN, (853, 481), 10, 0, (2, 2), 1, 1.2),
    ):
        (width, height), (across, down) = size, subsampling
        offset = (-0.5 if chroma_location in (0, 2, 4) else 0.0, {2: -0.5, 3: -0.5, 4: 0.5, 5: 0.5}.get(chroma_location, 0.0) if down == 2 else 0.0)
        chroma_size = (-(-width // across), -(-height // down))
        steps = 2 ** (bits - 8)
        largest = (2**bits - 1 << shift) if bits > 8 else 255
        full = 65535 if bits > 8 else 255
        stored = []
        for frame in decode(first, 3, size):
            frame = torch.from_numpy(frame.copy()).double()
            x, y = grid(*chroma_size)
            chroma = [sample(plane, x * across + offset[0], y * down + offset[1]) for plane in frame[1:]]
            # To limited range.
            codes = [(16 + frame[0] * 219 / 255) * steps] + [(128 + (plane - 128) * 224 / 255) * steps for plane in chroma]
            stored.append([(plane.round().clamp(0, 2**bits - 1) * 2**shift) for plane in codes])
        write(f"plane-{name}.planes", numpy.concatenate([plane.numpy().astype("<u2" if bits > 8 else "u1").ravel() for planes in stored for plane in planes]))

        def picture(planes, divisor):
            level = [-(-n // 64) * 64 // divisor for n in size]
            x, y = grid(*level)
            x, y = x * divisor, y * divisor
            code = [sample(planes[0], x, y)] + [sample(plane, (x - offset[0]) / across, (y - offset[1]) / down) for plane in planes[1:]]
            code = [plane / 2**shift / steps for plane in code]
            return to_rgb([(code[0] - 16) / 219, (code[1] - 128) / 224, (code[2] - 128) / 224])[None].float()

        flow, mask = network(model, [[picture(planes, divisor) for divisor in (16, 8, 4)] for planes in stored], time)
        outer = stored[0 if time < 1 else 2]
        merged = []
        for index in range(3):
            scale, position = ((1, 1), (0, 0)) if index == 0 else (subsampling, offset)
            x, y = grid(*(size if index == 0 else chroma_size))
            level = [(x * scale[0] + position[0]) / 4, (y * scale[1] + position[1]) / 4]
            motion = [sample(channel.double(), *level) * 4 / scale[n % 2] for n, channel in enumerate(flow[0])]
            weight = torch.sigmoid(sample(mask[0, 0].double(), *level))
            near = sample(stored[1][index], x + motion[0], y + motion[1])
            merged.append((near * weight + sample(outer[index], x + motion[2], y + motion[3]) * (1 - weight)) / full)
        assert max(plane.max() for plane in merged) * full <= largest
        write(f"plane-{name}.merged", numpy.concatenate([plane.numpy().astype("<f4").ravel() for plane in merged]))
        yield {"id": f"plane-{name}", "source": f"plane-{name}", "width": width, "height": height, "scale": 1, "time": time,
               "chromaLocation": chroma_location}


# MARK: Cuts

def cuts(ssim):
    size = (480, 270)
    source = decode(0, 1000, size, step=2 * FRAME_STEP).astype(numpy.float32)
    black = numpy.array([0, 128, 128], numpy.float32)[:, None, None]
    white = numpy.array([255, 128, 128], numpy.float32)[:, None, None]
    stream = list(source)
    first, last = source[0], source[-1]
    stream += [last * (1 - part) + first * part for part in numpy.linspace(0, 1, 9)]
    stream += [first * (1 - part) + black * part for part in numpy.linspace(0, 1, 7)]
    stream += [first * part + black * (1 - part) for part in numpy.linspace(0, 1, 4)]
    stream += [first * 0.4 + white * 0.6, first, first * 0.05 + white * 0.95, first]
    stream = numpy.stack(stream).round().astype(numpy.uint8)
    write("cuts.yuv", stream)

    def thumbnail(planes):
        values = torch.from_numpy(planes.copy()).float()
        values[1:] -= 128
        return F.interpolate(pad(to_rgb(values / 255)[None], 64), (32, 32), mode="bilinear", align_corners=False)

    thumbnails = [thumbnail(planes) for planes in stream]
    similarities = [ssim(before, after).item() for before, after in zip(thumbnails, thumbnails[1:])]
    return {"width": size[0], "height": size[1], "similarities": similarities}


def main():
    GOLDENS.mkdir(exist_ok=True)
    model, ssim = load_model()
    with torch.inference_mode():
        cases = []
        for case in (*network_cases(model), *plane_cases(model)):
            print(case["id"])
            cases.append(case)
        manifest = {"torch": torch.__version__, "cases": cases, "cuts": cuts(ssim)}
    (GOLDENS / "cases.json").write_text(json.dumps(manifest, indent=2) + "\n")


if __name__ == "__main__":
    main()
