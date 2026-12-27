# Prueba desechable. python measure.py <carpeta> <modelo.mlpackage>
import os, re, subprocess, sys, time, numpy as np, soundfile as sf, soxr, coremltools as ct
from sorter import *
from faster_whisper import WhisperModel
folder, path = sys.argv[1:]; R = 48000
model = ct.models.MLModel(path, compute_units=ct.ComputeUnit.CPU_AND_GPU); masks = lambda s: model.predict({'mix': s})['masks']
ears = WhisperModel('small', device='cpu', compute_type='int8')
load = lambda n: sf.read(f'{folder}/{n}.wav')[0]
db = lambda x: 10 * np.log10(np.mean(x ** 2) + 1e-12)
said = set(w for w in re.findall(r'\w+', open(folder + '/frases.txt').read().lower()) if len(w) > 4)
def words(x):   # palabras de las voces principales que saca un reconocedor obligado a escribir algo
    x = np.clip(x / (np.percentile(abs(x), 99.5) + 1e-9) * .4, -1, 1)
    segs, _ = ears.transcribe(soxr.resample(x, R, 16000).astype('f4'), language='es', temperature=0, condition_on_previous_text=False,
                              no_speech_threshold=None, log_prob_threshold=None, compression_ratio_threshold=None)
    text = ' '.join(s.text for s in segs); found = said & set(re.findall(r'\w+', text.lower()))
    return f'{len(found)}/{len(said)} {sorted(found)[:6]}'
def like(x, v):   # qué parte de x sigue la forma de la voz
    return 20 * np.log10(abs(np.dot(x, v)) / np.dot(v, v) + 1e-6)
half = lambda x: 10 * np.log10(np.array([np.mean(p ** 2) for p in np.array_split(x, len(x) // (R // 2))]) + 1e-9)
for scene in ('bar', 'casa'):
    mix, voice = load(scene + '-mix'), load(scene + '-voz'); true = {k: load(f'{scene}-{k}') for k in ('A', 'B', *KINDS)}
    main = true['A'] + true['B']; back = sum(true[k] for k in KINDS); rest = mix - voice
    print(f'\n=== {scene}. Voz aislada {db(voice):.1f}, principal {db(main):.1f}, fondo {db(back):.1f}; palabras en la voz {words(voice)}, en el resto {words(rest)}, en el fondo verdadero {words(back)}', flush=True)
    for source in ('original', 'resto'):
        for ratio in (False, True):
            x = mix if source == 'original' else rest; t = time.time()
            parts = [soxr.resample(p, SR, R)[:len(x)] for p in sort(soxr.resample(x, R, SR), masks, ratio)]
            took = time.time() - t; parts = [np.pad(p, (0, len(x) - len(p))) for p in parts]
            if source == 'original': parts[0] = parts[0] - voice   # la voz también cae en «gente»
            name = f'{scene}-{source}-' + ('reparto' if ratio else 'directo')
            print(f'-- {name}: {len(x) / R / took:.1f}x; suma frente al fondo, por medio segundo: {np.mean(abs(half(sum(parts)) - half(back))):.1f} dB')
            for k, p in zip(KINDS, parts):
                sf.write(f'{folder}/{name}-{k}.wav', p, R, subtype='FLOAT')
                snr = db(true[k]) - db(p - true[k]) if true[k].any() else float('nan')
                print(f'   {k}: nivel {db(p):.1f} (verdad {db(true[k]):.1f}), fidelidad {snr:.1f} dB, voz {like(p, main):.0f} dB, palabras {words(p)}', flush=True)
            low = f'{folder}/{name}-gente-baja.wav'; subprocess.run([folder + '/run', 'bajar', f'{folder}/{scene}-voz.wav', f'{folder}/{name}-gente.wav', low], check=True)
            p = sf.read(low)[0]; print(f'   gente, bajando la voz: nivel {db(p):.1f}, voz {like(p, main):.0f} dB, palabras {words(p)}', flush=True)
