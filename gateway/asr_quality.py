"""Acoustic/timeline checks. No phrase blacklist and no content logging."""
import math
import re
from dataclasses import dataclass


def normalized(text):
    return " ".join(re.findall(r"\w+", text.casefold()))


def repetitive_span(text):
    """Find a dense consecutive loop. This requests alignment, never deduplicates."""
    tokens=normalized(text).split()
    total=len(tokens)
    for width in range(1,min(8,total//6)+1):
        for start in range(total-width*6+1):
            motif=tokens[start:start+width]
            stop=start+width
            while stop+width<=total and tokens[stop:stop+width]==motif:
                stop+=width
            count=(stop-start)//width
            if count>=6 and stop-start>=12 and (stop-start)/total>=.6:
                return start,stop
    return None


def repetition_problem(text, words, duration):
    if repetitive_span(text) is None:
        return None
    if not words:
        return "REPETITION_REQUIRES_ALIGNMENT"
    if normalized(text)!=normalized(" ".join(w.word for w in words)):
        return "REPETITION_TEXT_ALIGNMENT_MISMATCH"
    previous_end=None
    probabilities=[]
    for word in words:
        start,end,prob=float(word.start),float(word.end),float(word.probability)
        if (not all(math.isfinite(x) for x in (start,end,prob)) or start<-.05 or
                end>duration+.5 or end-start<=.005 or
                (previous_end is not None and start<previous_end-.02)):
            return "UNSUPPORTED_REPETITION_TIMING"
        previous_end=end
        probabilities.append(prob)
    span=float(words[-1].end)-float(words[0].start)
    if span<=0 or len(normalized(text).split())/span>12:
        return "UNSUPPORTED_REPETITION_TIMING"
    if sum(probabilities)/len(probabilities)<.65:
        return "WEAK_REPETITION_ALIGNMENT"
    return None


def segment_problem(segments, duration, speech_duration=None):
    for item in segments:
        if not item.text.strip():
            continue
        start, end = float(item.start), float(item.end)
        if not math.isfinite(start) or not math.isfinite(end) or start < -.05 or end <= start or end > duration + .5:
            return "INVALID_TIMELINE"
        logprob, no_speech, compression = item.avg_logprob, item.no_speech_prob, item.compression_ratio
        if not all(math.isfinite(float(x)) for x in (logprob, no_speech, compression)):
            return "INVALID_CONFIDENCE"
        if no_speech > .8 and logprob < -.5:
            return "NO_SPEECH_CONFIDENCE"
        # This is a request for corroboration, not a deletion rule: plausible text can have
        # high token confidence even though the decoder itself doubts there was speech.
        if no_speech > .35 and len(normalized(item.text))>=24:
            return "SPEECH_EVIDENCE_CONFLICT"
        if logprob < -.75 and len(normalized(item.text)) >= 24:
            return "LOW_ACOUSTIC_CONFIDENCE"
        if compression > 2.4 and logprob < -.8:
            return "REPETITIVE_LOW_CONFIDENCE"
        loop_problem=repetition_problem(item.text,getattr(item,"words",None),duration)
        if loop_problem:
            return loop_problem
        if speech_duration is not None and speech_duration < .2 and len(normalized(item.text)) > 24:
            return "INSUFFICIENT_SPEECH"
    return None


@dataclass
class Recognition:
    text: str
    quality: str = "accepted"
    reason: str | None = None
    unverified: str = ""
    retried: bool = False
    evidence: list | None = None

    def fields(self):
        result = dict(quality=self.quality)
        if self.reason: result["qualityReason"] = self.reason
        if self.unverified: result["unverifiedText"] = self.unverified
        if self.evidence: result["qualityEvidence"] = self.evidence
        return result


def as_recognition(value):
    return value if isinstance(value, Recognition) else Recognition(value)


class AudioContext:
    """Only adjacent PCM from the same owner is retained; a gap/overlap resets context."""
    def __init__(self, rate=16000, seconds=25):
        self.limit = rate * seconds * 2
        self.pcm = b""
        self.end = None
        self.last_text = ""

    def before(self, start):
        if self.end != start:
            self.pcm = b""; self.last_text = ""; self.end = start
        return self.pcm

    def append(self, start, pcm, text=""):
        self.before(start)
        self.pcm = (self.pcm + pcm)[-self.limit:]
        self.end = start + len(pcm)//2
        self.last_text = text
