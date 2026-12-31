"""Times the built-in voice on this computer: voice_speed.py <model folder>"""
import glob, os, sys, time
import numpy as np, sherpa_onnx as s
print("cores", os.cpu_count())
for d in sys.argv[1:]:
    for provider in ("cpu", "coreml"):
        for threads in (2, 4):
            if provider == "coreml" and threads == 4: continue
            k = s.OfflineTtsKokoroModelConfig(model=glob.glob(d+"/model*.onnx")[0], voices=d+"/voices.bin", tokens=d+"/tokens.txt", lexicon=d+"/lexicon-gb-en.txt")
            a = time.time(); t = s.OfflineTts(s.OfflineTtsConfig(model=s.OfflineTtsModelConfig(kokoro=k, num_threads=threads, provider=provider))); load = time.time()-a
            out = []
            for text in ("Hey there.", "Hey there.", "It's thirty-eight degrees and clear in Boston right now.", "You'll want a coat tonight, though, because it drops below freezing after ten and stays there until morning."):
                a = time.time(); r = t.generate(text, sid=26, speed=1.0); out.append(f"{time.time()-a:.2f}/{len(r.samples)/r.sample_rate:.1f}s")
            print(os.path.basename(d), provider, threads, f"load {load:.1f}", *out, flush=True)
