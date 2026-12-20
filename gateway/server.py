"""Loopback speech inference gateway. Content is never logged."""
import asyncio
import contextlib
import hashlib
import heapq
import io
import itertools
import json
import os
from pathlib import Path
from typing import Literal
import secrets
import subprocess
import time
import uuid
import wave
from collections import OrderedDict
from contextlib import asynccontextmanager

import httpx
import numpy as np
from fastapi import Depends, FastAPI, File, Form, Header, HTTPException, UploadFile, WebSocket
from fastapi.websockets import WebSocketDisconnect
from pydantic import BaseModel, Field

from protocol import RATE, WINDOW, unpack_frame, segment
from asr_quality import as_recognition
from recognition import checked_decode

ROOT = Path(os.environ.get("LOI_MODEL_ROOT", str(Path.home() / ".cache/loi/models")))
MODELS = {"turbo": ROOT / "faster-whisper-large-v3-turbo", "large-v3": ROOT / "faster-whisper-large-v3"}
TOKEN_PATH = Path(os.environ.get("LOI_TOKEN_FILE", str(Path.home() / ".config/loi-community/gateway-token")))
TOKEN = TOKEN_PATH.read_text().strip() if TOKEN_PATH.exists() else os.environ.get("LOI_TOKEN", "")
def persistent_instance():
    # Random install identity, never a hardware ID or local path fingerprint.
    override = os.environ.get("LOI_INSTANCE_ID")
    if override:
        return str(uuid.UUID(override))
    directory = Path(os.environ.get("LOI_CONFIG_DIR", str(Path.home()/".config/loi-community")))
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    path = directory/"instance-id"
    try:
        with path.open() as file:
            return str(uuid.UUID(file.read().strip()))
    except FileNotFoundError:
        value = str(uuid.uuid4())
        try:
            fd = os.open(path, os.O_WRONLY|os.O_CREAT|os.O_EXCL, 0o600)
        except FileExistsError:
            return str(uuid.UUID(path.read_text().strip()))
        with os.fdopen(fd, "w") as file:
            file.write(value)
        return value


INSTANCE = persistent_instance()


SKIPPED_PARTIAL = object()


class Scheduler:
    """Foreground ASR only. Dictation precedes every queued meeting job."""
    def __init__(self):
        self.jobs = []
        self.counter = itertools.count()
        self.wake = asyncio.Event()
        self.active = False
        self.task = None
        self.partial_keys = {}

    async def start(self):
        self.task = asyncio.create_task(self.worker())

    async def run(self, priority, fn, *args, partial_key=None):
        if len(self.jobs) >= 128:
            raise HTTPException(429, "QUEUE_FULL")
        future = asyncio.get_running_loop().create_future()
        self.jobs.append((priority, time.monotonic(), next(self.counter), future, fn, args))
        if partial_key is not None:
            self.partial_keys[future] = partial_key
        self.wake.set()
        try:
            return await future
        finally:
            self.partial_keys.pop(future, None)

    def discard_partial(self, key):
        # Active CUDA work remains owned by worker() until it actually returns.
        for job in list(self.jobs):
            future = job[3]
            if self.partial_keys.get(future) == key:
                self.jobs.remove(job)
                if not future.done():
                    future.set_result(SKIPPED_PARTIAL)

    async def worker(self):
        while True:
            await self.wake.wait()
            while self.jobs:
                job = min(self.jobs, key=lambda j: (j[0], j[2]))
                self.jobs.remove(job)
                _, _, _, future, fn, args = job
                if future.cancelled():
                    continue
                self.active = True
                self.active_since = time.monotonic()
                try:
                    result = await asyncio.to_thread(fn, *args)
                    if not future.done(): future.set_result(result)
                except Exception as exc:
                    if not future.done(): future.set_exception(exc)
                finally:
                    self.active = False
                    self.active_since = None
            self.wake.clear()


class Models:
    def __init__(self):
        self.loaded = {}

    def prepare(self, name):
        if name not in MODELS or not MODELS[name].exists():
            raise ValueError("MODEL_NOT_FOUND")
        if name not in self.loaded:
            from faster_whisper import WhisperModel
            model = WhisperModel(str(MODELS[name]), device=os.environ.get("LOI_ASR_DEVICE", "cuda"), compute_type=os.environ.get("LOI_ASR_COMPUTE_TYPE", "int8_float16"),
                                 cpu_threads=4, num_workers=2, local_files_only=True)
            # VAD disabled: initialize decoder/CUDA even on silence.
            list(model.transcribe(np.zeros(RATE, np.float32), language="vi", beam_size=1,
                                  vad_filter=False, condition_on_previous_text=False)[0])
            self.loaded[name] = model
        return name

    def decode(self, name, pcm, language="vi-en", vocabulary="", beam=3, context=b"", previous_text="", force_context=False, following=b""):
        self.prepare(name)
        return checked_decode(self.loaded[name],pcm,language,vocabulary,beam,context,previous_text,force_context,following)


scheduler = Scheduler()
models = Models()
text_lock = asyncio.Lock()
jobs = OrderedDict()
sessions = {}
active_sockets = {}
cache = OrderedDict()
http = None
batch_contexts = OrderedDict()
repair_lock = asyncio.Lock()
repairs = {}


async def repair_once(key, args):
    # One background slot. Never occupy the foreground scheduler while waiting
    # for quiet or running a long alignment. The second CT2 worker shares weights.
    async with repair_lock:
        while (scheduler.active or scheduler.jobs or text_lock.locked() or
               any(sessions[s][0].purpose == "dictation" for s in active_sockets if s in sessions)):
            await asyncio.sleep(.05)
        model=args[0]
        if model not in models.loaded:
            await scheduler.run(20, models.prepare, model)
        return as_recognition(await asyncio.to_thread(models.decode,*args))


async def repair(key, args):
    if key not in repairs:
        if len(repairs)>=16: raise HTTPException(429,"REPAIR_QUEUE_FULL")
        task=asyncio.create_task(repair_once(key,args))
        repairs[key]=task
        task.add_done_callback(lambda _: repairs.pop(key,None))
    return await asyncio.shield(repairs[key])


@asynccontextmanager
async def lifespan(app):
    global http
    if len(TOKEN) < 24:
        raise RuntimeError("Configure a gateway token file (at least 24 characters).")
    http = httpx.AsyncClient(base_url=os.environ.get("LOI_OLLAMA_URL", "http://127.0.0.1:11434"), timeout=100, trust_env=False)
    await scheduler.start()
    yield
    scheduler.task.cancel()
    await http.aclose()


app = FastAPI(title="Lời gateway", version="1.0.0", lifespan=lifespan, docs_url=None, redoc_url=None)


def authorized(authorization: str | None):
    return bool(TOKEN) and secrets.compare_digest(authorization or "", "Bearer " + TOKEN)


def auth(authorization: str | None = Header(default=None)):
    if not authorized(authorization): raise HTTPException(401, "AUTH_REQUIRED")


async def local_text_models():
    response = await http.get("/api/tags")
    response.raise_for_status()
    return [m["name"] for m in response.json().get("models", [])]


async def text_inference(model, messages, max_tokens=800, json_mode=False, response_schema=None):
    if model not in await local_text_models(): raise HTTPException(404, "MODEL_NOT_FOUND")
    async with text_lock:
        # Admit short text work after queued ASR work. Already-running GPU work is not preemptible.
        deadline = time.monotonic() + 5
        while (scheduler.jobs or scheduler.active) and time.monotonic() < deadline:
            await asyncio.sleep(.1)
        body = dict(model=model, messages=messages, stream=False, think=False, keep_alive="10m",
                    options=dict(temperature=0, num_predict=min(max_tokens, 1800), num_ctx=8192))
        if response_schema is not None: body["format"] = response_schema
        elif json_mode: body["format"] = "json"
        response = await http.post("/api/chat", json=body)
        response.raise_for_status()
        return response.json().get("message", {}).get("content", "").strip()


@app.get("/v1/health")
async def health():
    return dict(status="ok", protocolVersion=1, instanceID=INSTANCE, version="1.0.2", asrQualityVersion=2, meetingLanguages=["auto","en"])


def gpu_snapshot():
    # Query the selected GPU without blocking the ASR event loop.
    try:
        result = subprocess.run(
            ["nvidia-smi", "-i", os.environ.get("LOI_GPU_INDEX", "0"), "--query-gpu=utilization.gpu,memory.free,memory.total",
             "--format=csv,noheader,nounits"],
            capture_output=True, text=True, check=True, timeout=1)
        utilization, free, total = map(int, result.stdout.strip().split(","))
        if 0 <= utilization <= 100 and 0 <= free <= total and total > 0:
            return dict(utilization=utilization, freeMiB=free, totalMiB=total)
    except (OSError, ValueError, subprocess.SubprocessError):
        pass
    return None


@app.get("/v1/load", dependencies=[Depends(auth)])
async def load():
    gpu = await asyncio.to_thread(gpu_snapshot)
    now = time.monotonic()
    wait = max((now - job[1] for job in scheduler.jobs if not job[3].done()), default=0)
    return dict(gpu=gpu, asrWaitMs=int(wait * 1000), asrActiveMs=int((now-getattr(scheduler,"active_since",now))*1000) if getattr(scheduler,"active_since",None) is not None else 0)


@app.get("/v1/models", dependencies=[Depends(auth)])
async def catalog():
    text = await local_text_models()
    return {"data": [dict(id=k, role="asr", streaming=True, loaded=k in models.loaded)
                     for k, p in MODELS.items() if p.exists()] + [dict(id=k, role="text") for k in text]}


class WarmRequest(BaseModel):
    role: str
    model: str


@app.post("/v1/warmup", dependencies=[Depends(auth)])
async def warmup(body: WarmRequest):
    if body.role not in {"asr", "text"}: raise HTTPException(400, "INVALID_ROLE")
    key = (body.role, body.model)
    for value in jobs.values():
        if value["key"] == key and (value["state"] not in {"failed"}) and (value["state"] != "ready" or (body.role == "asr" and body.model in models.loaded) or time.monotonic()-value.get("readyAt",0)<30):
            return {k:v for k,v in value.items() if k != "key"}
    if len(jobs) > 100: jobs.popitem(last=False)
    job = dict(jobID=str(uuid.uuid4()), key=key, role=body.role, model=body.model, state="loading")
    jobs[job["jobID"]] = job
    async def execute():
        start = time.monotonic()
        try:
            job["state"] = "inferencing"
            if body.role == "asr":
                await scheduler.run(0, models.prepare, body.model)
            else:
                await text_inference(body.model, [{"role":"user", "content":"Reply OK."}], 4)
            job.update(state="ready", readyAt=time.monotonic(), inferenceMS=round((time.monotonic()-start)*1000, 1))
        except Exception:
            job.update(state="failed", error="MODEL_WARMUP_FAILED")
    asyncio.create_task(execute())
    return {k:v for k,v in job.items() if k != "key"}


@app.get("/v1/warmup/{job_id}", dependencies=[Depends(auth)])
async def warm_status(job_id: str):
    if job_id not in jobs: raise HTTPException(404, "JOB_NOT_FOUND")
    return {k:v for k,v in jobs[job_id].items() if k != "key"}


class Source(BaseModel):
    sourceID: str = Field(max_length=100)
    slot: int = Field(ge=0, le=8)
    sampleRate: int = RATE
    channels: int = 1
    encoding: str = "pcm_s16le"


class SessionRequest(BaseModel):
    protocolVersion: int = 1
    purpose: str
    runID: str = Field(max_length=100)
    model: str
    sources: list[Source] = Field(min_length=1, max_length=2)
    language: str = "vi-en"
    vocabulary: str = Field(default="", max_length=2000)


@app.post("/v1/sessions", dependencies=[Depends(auth)])
async def create_session(body: SessionRequest):
    if (body.protocolVersion != 1 or body.purpose not in {"dictation", "meeting"}
        or len({s.slot for s in body.sources}) != len(body.sources)
        or any(s.sampleRate != RATE or s.channels != 1 or s.encoding != "pcm_s16le" for s in body.sources)):
        raise HTTPException(400, "UNSUPPORTED_PROTOCOL_OR_FORMAT")
    if body.language not in ({"auto","en","vi-en"} if body.purpose == "meeting" else {"vi-en"}): raise HTTPException(400,"UNSUPPORTED_LANGUAGE")
    if body.model not in MODELS: raise HTTPException(404, "MODEL_NOT_FOUND")
    for key, entry in list(sessions.items()):
        if key not in active_sockets and time.monotonic() - entry[1] > 120: sessions.pop(key, None)
    if len(sessions) >= 16: raise HTTPException(429, "SESSION_LIMIT")
    sid = str(uuid.uuid4())
    sessions[sid] = (body, time.monotonic())
    return dict(sessionID=sid, streamPath=f"/v1/sessions/{sid}/stream", protocolVersion=1)


@app.delete("/v1/sessions/{sid}", dependencies=[Depends(auth)])
async def cancel_session(sid: str):
    sessions.pop(sid, None)
    if sid in active_sockets:
        await active_sockets[sid].close(code=1000)
    return {"cancelled": True}


class Track:
    def __init__(self, source):
        self.source = source
        self.buffer = bytearray()
        self.start = None
        self.seq = -1
        self.end = False
        self.revision = 0
        self.last_partial = 0
        self.partial_end = -1
        self.last_text = ""


@app.websocket("/v1/sessions/{sid}/stream")
async def stream(ws: WebSocket, sid: str):
    if not authorized(ws.headers.get("authorization")):
        await ws.close(code=4401); return
    entry = sessions.get(sid)
    if not entry or sid in active_sockets:
        await ws.close(code=4404); return
    await ws.accept()
    active_sockets[sid] = ws
    config = entry[0]
    tracks = {s.slot: Track(s.sourceID) for s in config.sources}
    send_lock = asyncio.Lock()
    cancelled = False
    ended = False
    event_counter = itertools.count()
    async def emit(value):
        async with send_lock:
            await ws.send_json(dict(protocolVersion=1, sessionID=sid, eventID=str(next(event_counter)),
                                    **value))
    async def infer(track, raw, start, final):
        result = await scheduler.run(0 if config.purpose == "dictation" else 10, models.decode,
                                   config.model, raw, config.language, config.vocabulary, 3 if final else 1,b"",track.last_text,
                                   partial_key=None if final else (sid,track.source))
        if result is SKIPPED_PARTIAL or (not final and ended):
            return
        result = as_recognition(result)
        track.revision += 1
        if not cancelled:
            await emit(segment(config.runID, track.source, start, len(raw)//2, result.text, final, track.revision,**result.fields()))
            if final:
                track.last_text=result.text or result.unverified
                await emit(dict(type="coverage.final", runID=config.runID, sourceID=track.source,
                                startFrame=start, endFrame=start+len(raw)//2))

    async def pump():
        while not cancelled:
            work = False
            for track in tracks.values():
                window = WINDOW if config.purpose == "meeting" else RATE * 20
                if len(track.buffer) >= window * 2 or (ended and track.buffer):
                    size = min(window*2, len(track.buffer))
                    raw = bytes(track.buffer[:size]); del track.buffer[:size]
                    start = track.start; track.start += size//2
                    await infer(track, raw, start, True)
                    work = True
                elif (not ended and len(track.buffer) >= RATE and
                      track.start + len(track.buffer)//2 > track.partial_end and
                      time.monotonic() - track.last_partial >= .7):
                    track.last_partial = time.monotonic()
                    track.partial_end = track.start + len(track.buffer)//2
                    await infer(track, bytes(track.buffer), track.start, False)
                    work = True
            if ended and all(not t.buffer for t in tracks.values()):
                await emit(dict(type="session.completed", runID=config.runID))
                return
            if not work: await asyncio.sleep(.08)

    worker = asyncio.create_task(pump())
    await emit(dict(type="session.ready", runID=config.runID))
    try:
        while not ended:
            receive = asyncio.create_task(ws.receive())
            done, _ = await asyncio.wait({receive, worker}, timeout=90, return_when=asyncio.FIRST_COMPLETED)
            if not done: receive.cancel(); raise TimeoutError()
            if worker in done:
                receive.cancel(); await worker; break
            message = await receive
            if message["type"] == "websocket.disconnect": break
            if message.get("bytes") is not None:
                slot, seq, start, raw = unpack_frame(message["bytes"])
                if slot not in tracks: raise ValueError("UNKNOWN_SOURCE")
                track = tracks[slot]
                if seq <= track.seq: continue
                if track.start is None: track.start = start
                expected = track.start + len(track.buffer)//2
                if start != expected: raise ValueError("NON_CONTIGUOUS_AUDIO")
                if len(track.buffer) + len(raw) > RATE * 32 * 2: raise ValueError("BACKPRESSURE")
                track.buffer.extend(raw); track.seq = seq
                await emit(dict(type="audio.ack", runID=config.runID, sourceID=track.source,
                                sequence=seq, endFrame=start+len(raw)//2))
            elif message.get("text"):
                control = json.loads(message["text"])
                if control.get("type") == "input.end":
                    ended = True
                    for track in tracks.values():
                        scheduler.discard_partial((sid,track.source))
                elif control.get("type") == "session.cancel": cancelled = True; break
                else: raise ValueError("UNKNOWN_CONTROL")
        if ended: await asyncio.wait_for(worker, 90)
    except WebSocketDisconnect:
        pass
    except Exception:
        with contextlib.suppress(Exception): await emit(dict(type="error", code="STREAM_FAILED", retryable=True))
    finally:
        cancelled = True
        worker.cancel()
        with contextlib.suppress(asyncio.CancelledError, Exception): await worker
        sessions.pop(sid, None)
        active_sockets.pop(sid, None)
        with contextlib.suppress(Exception): await ws.close()


@app.post("/v1/audio/transcriptions", dependencies=[Depends(auth)])
async def transcribe(file: UploadFile = File(), model: str = Form("turbo"),
                     runID: str = Form(), sourceID: str = Form(), startFrame: int = Form(0),
                     language: str = Form("vi-en"), vocabulary: str = Form(""),
                     purpose: str = Form("meeting"),contextFile: UploadFile | None = File(None),
                     targetOffsetFrames: int = Form(0)):
    if purpose not in {"meeting","dictation"} or language not in ({"auto","en","vi-en"} if purpose == "meeting" else {"vi-en"}): raise HTTPException(400,"UNSUPPORTED_LANGUAGE")
    data = await file.read(1024*1024+1)
    if len(data) > 1024*1024 or startFrame < 0: raise HTTPException(413, "INVALID_AUDIO_SIZE")
    try:
        with wave.open(io.BytesIO(data)) as wav:
            if wav.getframerate() != RATE or wav.getnchannels() != 1 or wav.getsampwidth() != 2:
                raise ValueError()
            pcm = wav.readframes(wav.getnframes())
    except Exception: raise HTTPException(400, "UNSUPPORTED_FORMAT") from None
    before,following,context_hash=b"",b"",""
    if contextFile is not None:
        extra=await contextFile.read(1024*1024+1)
        try:
            if len(extra)>1024*1024 or targetOffsetFrames<0: raise ValueError()
            with wave.open(io.BytesIO(extra)) as wav:
                if wav.getframerate()!=RATE or wav.getnchannels()!=1 or wav.getsampwidth()!=2 or wav.getnframes()>RATE*30: raise ValueError()
                context_pcm=wav.readframes(wav.getnframes())
            offset=targetOffsetFrames*2
            if context_pcm[offset:offset+len(pcm)]!=pcm: raise ValueError()
            before,following=context_pcm[:offset],context_pcm[offset+len(pcm):]
            context_hash=(targetOffsetFrames,hashlib.sha256(extra).hexdigest())
        except Exception: raise HTTPException(400,"INVALID_AUDIO_CONTEXT") from None
    key = (runID, sourceID, startFrame, model, hashlib.sha256(data).hexdigest(), language, vocabulary,context_hash)
    if key in cache: return cache[key]
    try:
        owner=(runID,sourceID,model,language,vocabulary)
        now=time.monotonic()
        for old,(stamp,_) in list(batch_contexts.items()):
            if now-stamp>300: batch_contexts.pop(old,None)
        history=batch_contexts.get(owner,(now,None))[1]
        if contextFile is not None:
            result=await repair(key,(model,pcm,language,vocabulary[:2000],3,before,"",True,following))
        else:
            previous=history[1] if isinstance(history,tuple) and history[0]==startFrame else ""
            result=as_recognition(await scheduler.run(0 if purpose=="dictation" else 10,models.decode,
                                  model,pcm,language,vocabulary[:2000],3,b"",previous))
            history=(startFrame+len(pcm)//2,result.text or result.unverified)
            batch_contexts[owner]=(now,history); batch_contexts.move_to_end(owner)
        while len(batch_contexts)>32: batch_contexts.popitem(last=False)
    except HTTPException: raise
    except Exception: raise HTTPException(503, "INFERENCE_FAILED") from None
    response = dict(text=result.text, segments=[segment(runID, sourceID, startFrame, len(pcm)//2, result.text, True,**result.fields())])
    cache[key] = response
    if len(cache) > 128: cache.popitem(last=False)
    return response


class ChatRequest(BaseModel):
    model: str
    messages: list[dict[str, str]] = Field(max_length=10)
    max_tokens: int = Field(default=900, ge=1, le=1800)
    json_mode: bool = False
    response_schema: dict | None = None


@app.post("/v1/chat/completions", dependencies=[Depends(auth)])
async def chat(body: ChatRequest):
    if len(json.dumps(body.messages)) > 48000 or len(json.dumps(body.response_schema)) > 24000: raise HTTPException(413, "CONTEXT_TOO_LARGE")
    try:
        text = await text_inference(body.model, body.messages, body.max_tokens, body.json_mode, body.response_schema)
    except HTTPException: raise
    except Exception: raise HTTPException(503, "TEXT_INFERENCE_FAILED") from None
    return {"choices":[{"message":{"role":"assistant", "content":text}}]}
