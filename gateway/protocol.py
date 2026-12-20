"""Lời wire format. No dependencies on inference runtimes."""
import struct
import uuid

RATE = 16000
HEADER = struct.Struct(">4sBBHIQQIII")
WINDOW = RATE * 5


def unpack_frame(message: bytes):
    if len(message) < HEADER.size:
        raise ValueError("short frame")
    magic, version, flags, size, slot, seq, start, count, length, reserved = HEADER.unpack_from(message)
    if (magic != b"LOI1" or version != 1 or flags or reserved or size != 40
            or count > RATE or not count or length != count * 2 or len(message) != size + length):
        raise ValueError("invalid frame")
    return slot, seq, start, message[size:]


def segment_id(run, source, start):
    return str(uuid.uuid5(uuid.NAMESPACE_URL, f"loi:{run}:{source}:{start}"))


def segment(run, source, start, count, text, final, revision=1, **quality):
    return dict(type="transcript.segment", runID=run, sourceID=source,
                segmentID=segment_id(run, source, start), startFrame=start,
                endFrame=start + count, text=text, isFinal=final, revision=revision, **quality)
