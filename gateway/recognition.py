"""Checked large-v3 decoding, including a bounded context retry for suspicious output."""
import numpy as np
from asr_quality import Recognition, normalized, segment_problem, repetition_problem

RATE = 16000

def evidence_for(segments,stage):
    def finite(value): return float(value) if np.isfinite(value) else None
    return [dict(stage=stage,start=finite(s.start),end=finite(s.end),avgLogprob=finite(s.avg_logprob),
        noSpeech=finite(s.no_speech_prob),compression=finite(s.compression_ratio)) for s in segments if s.text.strip()]


def checked_decode(model, pcm, language="vi-en", vocabulary="", beam=3, context=b"", previous_text="", force_context=False, following=b""):
    audio = np.frombuffer(pcm, dtype="<i2").astype(np.float32) / 32768
    if len(audio) < RATE//5 or float(np.sqrt(np.mean(audio*audio))) < .0025:
        return Recognition("", "silence")
    options = dict(language=decode_language(language), task="transcribe", beam_size=beam,
                   temperature=0, condition_on_previous_text=False, vad_filter=True,
                   vad_parameters={"min_silence_duration_ms":250,"speech_pad_ms":120}, hotwords=vocabulary[:2000] or None)
    if force_context:
        # Explicit repairs already have a quarantined first pass on the Mac.
        initial_evidence, text, reason = [], "", "CONTEXT_RECHECK"
    else:
        output, info = model.transcribe(audio, **options)
        segments = list(output)
        initial_evidence=evidence_for(segments,"initial")
        text = " ".join(s.text.strip() for s in segments if s.text.strip())
        reason = segment_problem(segments, len(audio)/RATE, getattr(info,"duration_after_vad",None))
        if not reason and text and len(normalized(text))>=24 and normalized(text) == normalized(previous_text):
            reason = "REPEATED_ADJACENT_OUTPUT"
    if reason == "REPETITION_REQUIRES_ALIGNMENT" and beam>=3 and has_target_speech(audio):
        # Verify genuine repetitions on the same audio without waiting for neighbours.
        # Never shorten a repetition just because a second decode returns fewer words.
        checked, checked_info=model.transcribe(audio,**dict(options,word_timestamps=True,hallucination_silence_threshold=1.0))
        checked=list(checked)
        initial_evidence+=evidence_for(checked,"repetition_check")
        checked_text=" ".join(s.text.strip() for s in checked if s.text.strip())
        aligned=[w for s in checked for w in (getattr(s,"words",None) or [])]
        if (normalized(checked_text)==normalized(text) and
                not segment_problem(checked,len(audio)/RATE,getattr(checked_info,"duration_after_vad",None)) and
                not repetition_problem(checked_text,aligned,len(audio)/RATE) and
                all(s.no_speech_prob<=.15 and s.avg_logprob>=-.65 for s in checked if s.text.strip())):
            return Recognition(text,"accepted",evidence=initial_evidence)
    if not reason: return Recognition(text, "accepted" if text else "silence",evidence=initial_evidence)
    # A partial must not repeatedly run expensive context inference. Final/batch get beam=3.
    if beam<3 or len(context)+len(following)<RATE*5*2:
        return Recognition("", "uncertain", reason, text,evidence=initial_evidence)
    # Context may contain real speech while the target contains only noise.
    # Require speech in the target itself before aligning neighbouring sentences.
    if not has_target_speech(audio):
        return Recognition("","uncertain","NO_TARGET_SPEECH_EVIDENCE",text,True,initial_evidence)
    budget=max(0,RATE*30*2-len(pcm))
    following=following[:min(budget,RATE*10*2)]
    context=context[-(budget-len(following)):] if budget>len(following) else b""
    combined = np.frombuffer(context+pcm+following,dtype="<i2").astype(np.float32)/32768
    offset, end = len(context)/2/RATE, len(combined)/RATE
    target_end=offset+len(audio)/RATE
    retry_options = dict(options, word_timestamps=True, hallucination_silence_threshold=1.0)
    retry, retry_info = model.transcribe(combined, **retry_options)
    retried = list(retry)
    evidence=initial_evidence+evidence_for(retried,"context")
    target_segments=[s for s in retried if any(offset <= (float(w.start)+float(w.end))/2 < target_end
        for w in (getattr(s,"words",None) or []))]
    if not target_segments:
        return Recognition("","uncertain","NO_ALIGNED_CONTEXT_SPEECH",text,True,evidence)
    context_problem=segment_problem(target_segments,end)
    if context_problem:
        return Recognition("","uncertain",context_problem,text,True,evidence)
    # Recovery is deliberately stricter than ordinary decoding: alignment alone can fit a
    # memorized sentence to noise. Require stronger acoustic evidence after an initial failure.
    if any(s.no_speech_prob>.15 or s.avg_logprob<-.65 for s in target_segments if s.text.strip()):
        return Recognition("","uncertain","WEAK_CONTEXT_CORROBORATION",text,True,evidence)
    words=[]
    probabilities=[]
    target_words=[]
    for segment in target_segments:
        if not segment.text.strip(): continue
        alignment=getattr(segment,"words",None)
        if alignment is None:
            return Recognition("","uncertain","MISSING_CONTEXT_ALIGNMENT",text,True)
        for word in alignment:
            start,finish=float(word.start),float(word.end)
            if not np.isfinite(start) or not np.isfinite(finish) or finish<start or start<-.05 or finish>end+.5:
                return Recognition("","uncertain","INVALID_CONTEXT_ALIGNMENT",text,True)
            # A word belongs to exactly one window by midpoint; do not repeat the context text.
            if offset <= (start+finish)/2 < target_end and finish-start>.005:
                words.append(word.word)
                target_words.append(word)
                probabilities.append(float(getattr(word,"probability",float('nan'))))
    replacement="".join(words).strip()
    if not replacement:
        return Recognition("","uncertain","NO_ALIGNED_CONTEXT_SPEECH",text,True)
    if not probabilities or not all(np.isfinite(p) for p in probabilities) or sum(probabilities)/len(probabilities)<.65:
        return Recognition("","uncertain","WEAK_WORD_ALIGNMENT",text,True,evidence)
    loop_problem=repetition_problem(replacement,target_words,end)
    if loop_problem:
        return Recognition("","uncertain",loop_problem,text,True,evidence)
    return Recognition(replacement,"recovered",reason,retried=True,evidence=evidence)


def decode_language(language):
    if language not in {"auto", "en", "vi-en"}:
        raise ValueError("UNSUPPORTED_LANGUAGE")
    return {"auto": None, "en": "en", "vi-en": "vi"}[language]


def has_target_speech(audio):
    from faster_whisper.vad import get_speech_timestamps, VadOptions
    intervals=get_speech_timestamps(audio,VadOptions(min_silence_duration_ms=250,speech_pad_ms=120))
    return sum(item["end"]-item["start"] for item in intervals) >= RATE//5
