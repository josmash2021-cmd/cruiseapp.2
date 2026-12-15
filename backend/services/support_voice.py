"""Voice notes in the support chat (owner 2026-12-14, drawing
https://claude.ai/artifact/WScY7v9wH9VSBf8uEviVkE): the person records, the
server keeps the audio next to the chat's photos (same bucket, same folder,
UUID name) and writes the transcript, so support can listen AND read it and
the robot answers the text like any message.

Accepted: m4a/mp4 (AAC), raw AAC (ADTS), MP3 and WAV — sniffed from the
bytes, never trusted from the declared type. At most 5 MB and 120 s.
"""
from __future__ import annotations

import asyncio
import io
import logging
import os
import struct
from typing import Optional

MAX_BYTES = 5 * 1024 * 1024
MAX_SECONDS = 120.0
TRANSCRIBE_MODEL = os.getenv("SUPPORT_TRANSCRIBE_MODEL", "gpt-4o-mini-transcribe")

# sniffed kind → (content type, extension)
KINDS = {
    "m4a": ("audio/mp4", ".m4a"),
    "aac": ("audio/aac", ".aac"),
    "mp3": ("audio/mpeg", ".mp3"),
    "wav": ("audio/wav", ".wav"),
}


class VoiceError(ValueError):
    """The upload is not an acceptable voice note (shown to the client)."""


def sniff(data: bytes) -> Optional[str]:
    if len(data) < 12:
        return None
    if data[4:8] == b"ftyp":
        return "m4a"
    if data[:4] == b"RIFF" and data[8:12] == b"WAVE":
        return "wav"
    if data[:3] == b"ID3":
        return "mp3"
    if data[0] == 0xFF and (data[1] & 0xF6) == 0xF0:   # ADTS sync, layer 0
        return "aac"
    if data[0] == 0xFF and (data[1] & 0xE0) == 0xE0:   # MPEG audio frame sync
        return "mp3"
    return None


# ── Duration (no media library on the server) ─────────────────────────────

def _mp4_duration(data: bytes) -> Optional[float]:
    """Seconds from the movie header (mvhd) of an MP4/M4A."""
    def walk(start: int, end: int, depth: int) -> Optional[float]:
        i = start
        while i + 8 <= end and depth < 6:
            size, kind = struct.unpack(">I4s", data[i:i + 8])
            header = 8
            if size == 1 and i + 16 <= end:
                size = struct.unpack(">Q", data[i + 8:i + 16])[0]
                header = 16
            elif size == 0:
                size = end - i
            if size < header or i + size > end:
                return None
            if kind == b"mvhd":
                body = data[i + header:i + size]
                if not body:
                    return None
                if body[0] == 1 and len(body) >= 32:
                    scale, dur = struct.unpack(">IQ", body[20:32])
                elif len(body) >= 20:
                    scale, dur = struct.unpack(">II", body[12:20])
                else:
                    return None
                return dur / scale if scale else None
            if kind in (b"moov", b"trak", b"mdia"):
                found = walk(i + header, i + size, depth + 1)
                if found is not None:
                    return found
            i += size
        return None
    try:
        return walk(0, len(data), 0)
    except struct.error:
        return None


def _wav_duration(data: bytes) -> Optional[float]:
    try:
        i = 12
        byte_rate = None
        while i + 8 <= len(data):
            cid, size = struct.unpack("<4sI", data[i:i + 8])
            if cid == b"fmt " and size >= 16:
                byte_rate = struct.unpack("<I", data[i + 16:i + 20])[0]
            elif cid == b"data":
                if not byte_rate:
                    return None
                size = min(size, len(data) - i - 8)
                return size / byte_rate
            i += 8 + size + (size & 1)
    except struct.error:
        return None
    return None


_AAC_RATES = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050,
              16000, 12000, 11025, 8000, 7350]


def _adts_duration(data: bytes) -> Optional[float]:
    i, frames, rate = 0, 0, None
    while i + 7 <= len(data):
        if data[i] != 0xFF or (data[i + 1] & 0xF6) != 0xF0:
            break
        idx = (data[i + 2] >> 2) & 0x0F
        if idx >= len(_AAC_RATES):
            return None
        rate = rate or _AAC_RATES[idx]
        length = ((data[i + 3] & 0x03) << 11) | (data[i + 4] << 3) | (data[i + 5] >> 5)
        if length < 7:
            break
        blocks = (data[i + 6] & 0x03) + 1
        frames += blocks
        i += length
    return frames * 1024 / rate if rate and frames else None


_MP3_BITRATES = {  # MPEG-1 layer III, MPEG-2/2.5 layer III (kbps)
    1: [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320],
    2: [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160],
}


def _mp3_duration(data: bytes) -> Optional[float]:
    i = 0
    if data[:3] == b"ID3" and len(data) >= 10:
        i = 10 + ((data[6] & 0x7F) << 21 | (data[7] & 0x7F) << 14 | (data[8] & 0x7F) << 7 | (data[9] & 0x7F))
    while i + 4 <= len(data) and not (data[i] == 0xFF and (data[i + 1] & 0xE0) == 0xE0):
        i += 1
    if i + 4 > len(data):
        return None
    b1, b2 = data[i + 1], data[i + 2]
    version = (b1 >> 3) & 0x03          # 3 = MPEG-1, 2 = MPEG-2, 0 = MPEG-2.5
    rates = {3: [44100, 48000, 32000], 2: [22050, 24000, 16000], 0: [11025, 12000, 8000]}
    if version not in rates or ((b2 >> 2) & 0x03) == 3:
        return None
    rate = rates[version][(b2 >> 2) & 0x03]
    table = _MP3_BITRATES[1 if version == 3 else 2]
    bitrate = table[(b2 >> 4) & 0x0F] if ((b2 >> 4) & 0x0F) < len(table) else 0
    samples = 1152 if version == 3 else 576
    # A Xing/Info header knows the exact frame count (VBR files).
    for tag in (b"Xing", b"Info"):
        j = data.find(tag, i, i + 200)
        if j != -1 and j + 12 <= len(data) and data[j + 7] & 0x01:
            frames = struct.unpack(">I", data[j + 8:j + 12])[0]
            return frames * samples / rate
    if not bitrate:
        return None
    return (len(data) - i) * 8 / (bitrate * 1000)


def duration_of(kind: str, data: bytes) -> Optional[float]:
    return {"m4a": _mp4_duration, "wav": _wav_duration,
            "aac": _adts_duration, "mp3": _mp3_duration}[kind](data)


def check(data: bytes, client_duration: Optional[float] = None) -> tuple[str, float]:
    """(kind, seconds) or VoiceError. The duration read from the file wins; the
    app's own measure is the fallback when the file does not say."""
    if not data:
        raise VoiceError("Empty file")
    if len(data) > MAX_BYTES:
        raise VoiceError(f"Voice note too large: {len(data)} bytes (max {MAX_BYTES})")
    kind = sniff(data)
    if kind is None:
        raise VoiceError("Unsupported audio type (use m4a, aac, mp3 or wav)")
    seconds = duration_of(kind, data)
    if seconds is None and client_duration is not None and client_duration > 0:
        seconds = float(client_duration)
    if seconds is None:
        raise VoiceError("Could not read the length of the voice note")
    if seconds > MAX_SECONDS + 1:
        raise VoiceError(f"Voice note too long: {seconds:.0f} s (max {MAX_SECONDS:.0f} s)")
    if seconds <= 0:
        raise VoiceError("Voice note is empty")
    return kind, round(seconds, 1)


# ── Transcription ─────────────────────────────────────────────────────────

_client = None


def _openai_client():
    global _client
    if _client is not None:
        return _client
    key = os.getenv("OPENAI_API_KEY", "")
    if not key:
        return None
    import openai
    _client = openai.AsyncOpenAI(api_key=key)
    return _client


async def transcribe(data: bytes, kind: str, lang: str) -> str:
    """The text of the note, in the person's language hint ("es"/"en").
    Returns "" when no transcription is possible (logged) — the note is still
    kept and support can listen to it."""
    client = _openai_client()
    if client is None:
        logging.warning("[SupportVoice] OPENAI_API_KEY not set — voice note kept without a transcript")
        return ""
    ctype, ext = KINDS[kind]
    hint = "es" if (lang or "").lower().startswith("es") else "en"
    try:
        resp = await asyncio.wait_for(client.audio.transcriptions.create(
            model=TRANSCRIBE_MODEL,
            file=(f"voice{ext}", io.BytesIO(data), ctype),
            language=hint,
        ), timeout=60)
    except Exception as e:
        logging.warning("[SupportVoice] transcription failed (%s): %s", TRANSCRIBE_MODEL, type(e).__name__)
        return ""
    text = getattr(resp, "text", None)
    if text is None and isinstance(resp, dict):
        text = resp.get("text")
    return " ".join(str(text or "").split())[:4000]
