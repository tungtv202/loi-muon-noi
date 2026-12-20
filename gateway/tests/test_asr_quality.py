import sys,unittest
from pathlib import Path
from types import SimpleNamespace as Item
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from unittest.mock import patch
import numpy as np
from asr_quality import AudioContext,segment_problem,Recognition
from recognition import checked_decode

def part(text="Real speech",start=0,end=5,**kwargs):
    return Item(text=text,start=start,end=end,avg_logprob=kwargs.get("logprob",-.14),
                no_speech_prob=kwargs.get("no_speech",.1),compression_ratio=kwargs.get("compression",.89),words=kwargs.get("words"))

class Model:
    def __init__(self,*outputs): self.outputs=list(outputs);self.calls=[]
    def transcribe(self,audio,**options):
        self.calls.append((len(audio),options))
        return iter(self.outputs.pop(0)),Item(duration_after_vad=len(audio)/16000)

PCM=np.full(80000,1000,dtype="<i2").tobytes()

class QualityTests(unittest.TestCase):
    def test_five_second_audio_cannot_accept_thirty_second_claim_even_with_high_confidence(self):
        bad=part("Please subscribe to Example Channel",end=29.98)
        self.assertEqual(segment_problem([bad],5),"INVALID_TIMELINE")
        result=checked_decode(Model([bad]),PCM)
        self.assertEqual(result.quality,"uncertain");self.assertEqual(result.text,"")
        self.assertIn("subscribe",result.unverified)

    def test_small_timestamp_rounding_and_real_subscribe_are_not_blacklisted(self):
        phrase="Hãy subscribe cho kênh của tôi."
        result=checked_decode(Model([part(phrase,end=5.02)]),PCM)
        self.assertEqual(result.text,phrase);self.assertEqual(result.quality,"accepted")
        self.assertEqual(segment_problem([part("This is a sufficiently long actual sentence",no_speech=.95,logprob=-.1)],5),"SPEECH_EVIDENCE_CONFLICT")

    def test_context_alignment_emits_only_target_words_and_no_previous_or_future_text(self):
        words=[Item(word=" Old",start=1,end=2,probability=.9),Item(word=" target",start=5.1,end=6,probability=.9),Item(word=" speech",start=8,end=9,probability=.9),Item(word=" future",start=11,end=12,probability=.9)]
        model=Model([part(end=29.98)],[part("Old target speech future",end=14,words=words)])
        result=checked_decode(model,PCM,context=PCM,following=PCM)
        self.assertEqual(result.quality,"recovered");self.assertEqual(result.text,"target speech")
        self.assertTrue(model.calls[1][1]["word_timestamps"])
        self.assertEqual(model.calls[1][1]["hallucination_silence_threshold"],1.0)

    def test_explicit_repair_skips_quarantined_first_pass(self):
        words=[Item(word=" recovered",start=5.1,end=6,probability=.99)]
        model=Model([part("recovered",end=9,words=words)])
        result=checked_decode(model,PCM,context=PCM,force_context=True)
        self.assertEqual(result.text,"recovered")
        self.assertEqual(len(model.calls),1)
        self.assertEqual(model.calls[0][0],160000)

    def test_partial_does_not_start_expensive_retry_and_failed_retry_stays_quarantined(self):
        model=Model([part(end=30)])
        result=checked_decode(model,PCM,beam=1,context=PCM)
        self.assertEqual(len(model.calls),1);self.assertEqual(result.quality,"uncertain")
        result=checked_decode(Model([part(end=30)],[part(end=30)]),PCM,context=PCM)
        self.assertEqual(result.quality,"uncertain");self.assertEqual(result.text,"")

    def test_repeated_real_phrase_requires_alignment_instead_of_being_deleted(self):
        phrase="This is a deliberate repeated sentence."
        words=[Item(word=" "+word,start=5+i*.2,end=5.15+i*.2,probability=.9) for i,word in enumerate(phrase.split())]
        model=Model([part(phrase)],[part(phrase,end=9,words=words)])
        result=checked_decode(model,PCM,context=PCM,previous_text=phrase)
        self.assertEqual(result.text,phrase);self.assertEqual(result.quality,"recovered")

    def test_context_is_bounded_and_gap_or_overlap_resets_audio(self):
        context=AudioContext()
        self.assertEqual(context.before(100),b"")
        context.append(100,PCM,"first")
        self.assertEqual(context.before(80100),PCM)
        self.assertEqual(context.last_text,"first")
        self.assertEqual(context.before(80101),b"")
        self.assertEqual(context.last_text,"")
        for i in range(10): context.append(80101+i*80000,PCM)
        self.assertEqual(len(context.pcm),16000*25*2)
        self.assertEqual(context.before(0),b"")

    def test_silence_skips_model_and_bad_alignment_cannot_escape_quarantine(self):
        model=Model()
        self.assertEqual(checked_decode(model,b"\0"*160000).quality,"silence")
        self.assertFalse(model.calls)
        words=[Item(word=" impossible",start=1,end=50)]
        result=checked_decode(Model([part(end=30)],[part(end=10,words=words)]),PCM,context=PCM)
        self.assertEqual(result.quality,"uncertain")
    def test_plausible_alignment_with_weak_acoustic_evidence_stays_uncertain(self):
        words=[Item(word=" Guess",start=5.1,end=6,probability=.99)]
        result=checked_decode(Model([part(end=30)],[part("Guess",end=9,no_speech=.3,words=words)]),PCM,context=PCM)
        self.assertEqual(result.quality,"uncertain");self.assertEqual(result.text,"")
        result=checked_decode(Model([part(end=30)],[part("Guess",end=9,words=[Item(word=" Guess",start=5.1,end=6,probability=.2)])]),PCM,context=PCM)
        self.assertEqual(result.quality,"uncertain");self.assertEqual(result.reason,"WEAK_WORD_ALIGNMENT")

if __name__=='__main__':unittest.main()

class MeetingLanguageTests(unittest.TestCase):
    def test_explicit_english_reaches_decoder_and_unknown_language_is_rejected(self):
        model=Model([part()])
        checked_decode(model,PCM,language="en")
        self.assertEqual(model.calls[0][1]["language"],"en")
        with self.assertRaises(ValueError):
            checked_decode(Model(),PCM,language="xx")
    def test_bad_neighbour_cannot_veto_well_aligned_target(self):
        words=[Item(word=" actual",start=5.1,end=6,probability=.95)]
        output=[part("unrelated bad neighbour",start=0,end=3,no_speech=.99),
                part("actual",start=5,end=8,words=words)]
        result=checked_decode(Model(output),PCM,language="en",context=PCM,force_context=True)
        self.assertEqual(result.quality,"recovered")
        self.assertEqual(result.text,"actual")

class LowConfidenceTests(unittest.TestCase):
    def test_low_confidence_fluent_claim_requires_audio_corroboration(self):
        result=checked_decode(Model([part("A fluent sentence with no reliable acoustic support",logprob=-.91,no_speech=0)]),PCM,language="en")
        self.assertEqual(result.quality,"uncertain")
        self.assertEqual(result.reason,"LOW_ACOUSTIC_CONFIDENCE")

class RepairReasonTests(unittest.TestCase):
    def test_context_failure_reports_actual_reason_without_accepting_text(self):
        words=[Item(word=" questionable",start=5.1,end=6,probability=.99)]
        result=checked_decode(Model([part("This is a long questionable sentence",end=9,no_speech=.5,words=words)]),PCM,language="en",context=PCM,force_context=True)
        self.assertEqual(result.quality,"uncertain")
        self.assertEqual(result.text,"")
        self.assertEqual(result.reason,"SPEECH_EVIDENCE_CONFLICT")


# Fake decoder fixtures use a constant tone, not actual speech.
def setUpModule():
    global target_vad_patch
    target_vad_patch=patch("recognition.has_target_speech",return_value=True)
    target_vad_patch.start()

def tearDownModule():
    target_vad_patch.stop()

class TargetSpeechTests(unittest.TestCase):
    def test_neighbour_speech_cannot_fill_a_noise_only_target(self):
        model=Model([part("A neighbour can be very convincing",end=9)])
        with patch("recognition.has_target_speech",return_value=False):
            result=checked_decode(model,PCM,language="en",context=PCM,following=PCM,force_context=True)
        self.assertEqual(result.quality,"uncertain")
        self.assertEqual(result.reason,"NO_TARGET_SPEECH_EVIDENCE")
        self.assertEqual(result.text,"")
        self.assertEqual(model.calls,[])

    def test_unavailable_vad_does_not_accept_a_guess(self):
        with patch("recognition.has_target_speech",side_effect=RuntimeError("VAD unavailable")):
            with self.assertRaises(RuntimeError):
                checked_decode(Model(),PCM,language="en",context=PCM,force_context=True)

class RepetitionTests(unittest.TestCase):
    def test_high_confidence_decoder_loop_is_not_accepted_without_alignment(self):
        phrase="See you, "*66
        result=checked_decode(Model([part(phrase,end=5,logprob=-.156,no_speech=0,compression=23.4)],[part(phrase,end=5,logprob=-.156,no_speech=0,compression=23.4)]),PCM,language="en")
        self.assertEqual(result.quality,"uncertain")
        self.assertEqual(result.reason,"REPETITION_REQUIRES_ALIGNMENT")
        self.assertEqual(result.text,"")
        self.assertEqual(result.unverified,phrase.strip())

    def test_everyday_repetition_is_preserved_verbatim(self):
        for phrase in ["See you, see you, see you.", "No, no, no!", "Really, really great. Thank you."]:
            result=checked_decode(Model([part(phrase)]),PCM,language="en")
            self.assertEqual(result.text,phrase)
            self.assertEqual(result.quality,"accepted")

    def test_many_genuine_repetitions_survive_acoustic_alignment_without_deduplication(self):
        phrase=" ".join(["no"]*12)
        words=[Item(word=" no",start=5.1+i*.1,end=5.19+i*.1,probability=.95) for i in range(12)]
        model=Model([part(phrase)],[part(phrase)],[part(phrase,start=5.1,end=6.3,words=words)])
        result=checked_decode(model,PCM,language="en",context=PCM)
        self.assertEqual(result.quality,"recovered")
        self.assertEqual(result.text,phrase)
        self.assertEqual(result.text.split().count("no"),12)

    def test_overlap_zero_length_impossible_rate_and_text_mismatch_stay_uncertain(self):
        from asr_quality import repetition_problem
        phrase=" ".join(["see you"]*10)
        words=[Item(word=" "+w,start=i*.1,end=i*.1+.09,probability=.99) for i,w in enumerate(phrase.split())]
        self.assertIsNone(repetition_problem(phrase,words,5))
        words[1].start=0
        self.assertEqual(repetition_problem(phrase,words,5),"UNSUPPORTED_REPETITION_TIMING")
        words=[Item(word=" "+w,start=i*.01,end=i*.01+.009,probability=.99) for i,w in enumerate(phrase.split())]
        self.assertEqual(repetition_problem(phrase,words,5),"UNSUPPORTED_REPETITION_TIMING")
        self.assertEqual(repetition_problem(phrase,words[:-1],5),"REPETITION_TEXT_ALIGNMENT_MISMATCH")

    def test_loops_across_decoder_segments_are_checked_on_target_reconstruction(self):
        phrase=" ".join(["see you"]*10)
        pieces=[]
        for i in range(10):
            words=[Item(word=" see",start=5.1+i*.01,end=5.109+i*.01,probability=.99),
                   Item(word=" you",start=5.109+i*.01,end=5.118+i*.01,probability=.99)]
            pieces.append(part("see you",start=5.1,end=6,words=words))
        result=checked_decode(Model(pieces),PCM,language="en",context=PCM,force_context=True)
        self.assertEqual(result.quality,"uncertain")
        self.assertNotEqual(result.text,phrase)

    def test_genuine_dense_repetition_can_be_confirmed_on_same_audio(self):
        phrase=" ".join(["no"]*12)
        words=[Item(word=" no",start=.1+i*.1,end=.19+i*.1,probability=.95) for i in range(12)]
        model=Model([part(phrase)],[part(phrase,start=.1,end=1.3,words=words)])
        result=checked_decode(model,PCM,language="en")
        self.assertEqual(result.quality,"accepted")
        self.assertEqual(result.text,phrase)
        self.assertEqual(len(model.calls),2)
        self.assertTrue(model.calls[1][1]["word_timestamps"])

    def test_second_decode_must_not_silently_reduce_genuine_repetition_count(self):
        phrase=" ".join(["no"]*12)
        words=[Item(word=" no",start=.1+i*.1,end=.19+i*.1,probability=.95) for i in range(2)]
        result=checked_decode(Model([part(phrase)],[part("no no",start=.1,end=.3,words=words)]),PCM,language="en")
        self.assertEqual(result.quality,"uncertain")
        self.assertEqual(result.text,"")
        self.assertEqual(result.unverified,phrase)

    def test_partial_loop_does_not_start_additional_gpu_decode(self):
        phrase="See you, "*66
        model=Model([part(phrase)])
        result=checked_decode(model,PCM,language="en",beam=1)
        self.assertEqual(result.quality,"uncertain")
        self.assertEqual(result.text,"")
        self.assertEqual(len(model.calls),1)
