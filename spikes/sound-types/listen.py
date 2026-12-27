# Prueba desechable: lo que oye Jose Manuel, con una sola red y dos distancias de la música. python listen.py <escenas> <modelos> <lejos|cerca>
import base64, re, subprocess, sys, time, numpy as np, soundfile as sf, soxr, coremltools as ct
from faster_whisper import WhisperModel
from sorter import *
folder, path, where = sys.argv[1:]; R = 48000
f, a, b, j, e = [ct.models.MLModel(f'{path}/gente-{p}.mlpackage', compute_units=ct.ComputeUnit.CPU_ONLY) for p in ('front', 'across', 'along', 'join', 'back')]
one = lambda s: chain(lambda s: f.predict({'mix': s})['x'], lambda x: a.predict({'x': x})['z'], lambda z: b.predict({'z': z})['y'], lambda y, s: j.predict({'y': y, 'start': s})['next'], lambda y: e.predict({'y': y})['mask'], s)
load = lambda n: sf.read(f'{folder}/{n}.wav')[0]; db = lambda x: 10 * np.log10(np.mean(x ** 2) + 1e-12)
t = {k: load('bar-' + k) for k in ('A', 'B', *KINDS)}; n = len(t['A']); voice = load('bar-voz')
if where == 'cerca':   # la misma canción, con mucho menos eco
    x, s = sf.read('m.ogg', always_2d=True); dry = np.resize(soxr.resample(x.mean(1), s, R)[8 * R:], n); m = .85 * dry / dry.std() + .5 * t['musica'] / t['musica'].std(); t['musica'] = m / m.std() * t['musica'].std()
mix = sum(t.values()); main = t['A'] + t['B']; back = mix - main; start = time.time()
parts = sort(soxr.resample(mix, R, SR), lambda s: np.stack([one(s)] * 3))['red-gente']; print(f'CASO {where}: una red, {n / R / (time.time() - start):.2f}x')
fit = lambda p: np.pad(soxr.resample(p, SR, R)[:n], (0, max(0, n - len(soxr.resample(p, SR, R)))))
people, music, noise = [fit(p) for p in parts]
out = {'original': mix, 'musica': music, 'ambiente': noise, 'fondo': music + noise}
if where == 'lejos':
    out['voz'] = voice; sf.write('resto.wav', mix - voice, R, subtype='FLOAT')
    subprocess.run([folder + '/run', 'bajar', f'{folder}/bar-voz.wav', 'resto.wav', 'hoy.wav'], check=True); out['fondo-hoy'] = sf.read('hoy.wav')[0]
ears = WhisperModel('small', device='cpu', compute_type='int8'); said = set(w for w in re.findall(r'\w+', open(folder + '/frases.txt').read().lower()) if len(w) > 4)
true = {'musica': t['musica'], 'ambiente': t['gente'] + t['ruidos'], 'fondo': back, 'fondo-hoy': back}
for k, x in out.items():
    y = np.clip(x / np.percentile(abs(x), 99.5) * .4, -1, 1); segs, _ = ears.transcribe(soxr.resample(y, R, 16000).astype('f4'), language='es', temperature=0, condition_on_previous_text=False, no_speech_threshold=None, log_prob_threshold=None, compression_ratio_threshold=None)
    found = said & set(re.findall(r'\w+', ' '.join(s.text for s in segs).lower()))
    print(f'CASO {where} {k}: nivel {db(x):.1f}, fidelidad {db(true[k]) - db(x[:n] - true[k]) if k in true else 0:.1f}, voz {20 * np.log10(abs(x[:n] @ main) / (main @ main)):.0f}, palabras {len(found)}/{len(said)}', flush=True)
    sf.write(k + '.wav', x, R, subtype='FLOAT'); subprocess.run(['afconvert', '-f', 'm4af', '-d', 'aac', '-b', '128000', k + '.wav', k + '.m4a'], check=True)
    c = base64.b64encode(open(k + '.m4a', 'rb').read()).decode(); print(f'S:SONIDO {where}-{k}')
    for i in range(0, len(c), 60000): print('S:' + c[i:i + 60000])
print('S:FIN', flush=True)
