# Prueba desechable: HTDemucs frente a la red de tipos, en las mismas escenas. python music.py <escenas> <modelos> <lejos|cerca>
import base64, os, re, subprocess, sys, time, numpy as np, soundfile as sf, soxr, torch, coremltools as ct
from demucs.apply import apply_model
from demucs.pretrained import get_model
from faster_whisper import WhisperModel
from huggingface_hub import hf_hub_download
from sorter import *
folder, path, where = sys.argv[1:]; R = 48000
load = lambda n: sf.read(f'{folder}/{n}.wav')[0]; db = lambda x: 10 * np.log10(np.mean(x ** 2) + 1e-12)
t = {k: load('bar-' + k) for k in ('A', 'B', *KINDS)}; n = len(t['A'])
if where == 'cerca':   # la misma canción, con mucho menos eco
    x, s = sf.read('m.ogg', always_2d=True); dry = np.resize(soxr.resample(x.mean(1), s, R)[8 * R:], n); m = .85 * dry / dry.std() + .5 * t['musica'] / t['musica'].std(); t['musica'] = m / m.std() * t['musica'].std()
mix = sum(t.values()); main = t['A'] + t['B']; back = mix - main; crowd = t['gente'] + t['ruidos']; out = {'original': mix}
sf.write('mix.wav', mix, R, subtype='FLOAT'); subprocess.run([folder + '/run', 'aislar', 'mix.wav', 'voz.wav'], check=True)
voice = sf.read('voz.wav')[0][:n]; voice = np.pad(voice, (0, n - len(voice))); out['voz'] = voice
sf.write('resto.wav', mix - voice, R, subtype='FLOAT'); subprocess.run([folder + '/run', 'bajar', 'voz.wav', 'resto.wav', 'hoy.wav'], check=True); out['fondo-hoy'] = sf.read('hoy.wav')[0]

# La red de tipos, igual que en la página
f, a, b, j, e = [ct.models.MLModel(f'{path}/gente-{p}.mlpackage', compute_units=ct.ComputeUnit.CPU_ONLY) for p in ('front', 'across', 'along', 'join', 'back')]
one = lambda s: chain(lambda s: f.predict({'mix': s})['x'], lambda x: a.predict({'x': x})['z'], lambda z: b.predict({'z': z})['y'], lambda y, s: j.predict({'y': y, 'start': s})['next'], lambda y: e.predict({'y': y})['mask'], s)
def fit(p, rate=SR): y = soxr.resample(p, rate, R)[:n]; return np.pad(y, (0, n - len(y)))
parts = sort(soxr.resample(mix, R, SR), lambda s: np.stack([one(s)] * 3))['red-gente']; _, tm, ta = [fit(p) for p in parts]
out['tiger-musica'], out['tiger-ambiente'] = tm, ta

net = get_model('htdemucs'); core = net.models[0].eval(); print('CASO fuentes', net.sources, 'segmento', float(core.segment))
def demucs(x):   # batería + bajo + otros; lo que el modelo llama voz se queda fuera
    w = torch.from_numpy(np.stack([soxr.resample(x, R, SR)] * 2).astype('f4')); ref = w.mean(0); began = time.time()
    with torch.inference_mode(): y = apply_model(net, ((w - ref.mean()) / ref.std())[None], shifts=0, overlap=.25)[0] * ref.std() + ref.mean()
    print(f'CASO {where} HTDemucs en PyTorch: {n / R / (time.time() - began):.2f}x', flush=True)
    return fit(sum(y[i] for i, k in enumerate(net.sources) if k != 'vocals').mean(0).numpy())
rest = tm + ta; whole = demucs(mix); clean = demucs(rest); second = demucs(ta)
out['directo-musica'], out['directo-ambiente'] = whole, rest - whole
out['demucs-musica'], out['demucs-ambiente'] = clean, rest - clean
out['ambos-musica'], out['ambos-ambiente'] = tm + second, ta - second

ears = WhisperModel('small', device='cpu', compute_type='int8'); said = set(w for w in re.findall(r'\w+', open(folder + '/frases.txt').read().lower()) if len(w) > 4)
E = [abs(spectrum(soxr.resample(s, R, SR)).numpy()) ** 2 for s in (main, t['musica'], crowd)]; W = [x / (sum(E) + 1e-12) for x in E]; M = abs(spectrum(soxr.resample(mix, R, SR)).numpy()) ** 2
for k, x in out.items():
    y = np.clip(x / np.percentile(abs(x), 99.5) * .4, -1, 1); segs, _ = ears.transcribe(soxr.resample(y, R, 16000).astype('f4'), language='es', temperature=0, condition_on_previous_text=False, no_speech_threshold=None, log_prob_threshold=None, compression_ratio_threshold=None)
    found = said & set(re.findall(r'\w+', ' '.join(s.text for s in segs).lower())); real = t['musica'] if k.endswith('musica') else crowd if k.endswith('ambiente') else back if k == 'fondo-hoy' else None
    P = abs(spectrum(soxr.resample(x, R, SR)).numpy()) ** 2; got = [10 * np.log10(P[w > .8].sum() / M[w > .8].sum() + 1e-9) for w in W]
    print(f'CASO {where} {k}: nivel {db(x):.1f}, fidelidad {db(real) - db(x - real) if real is not None else 0:.1f}, palabras {len(found)}/{len(said)}, lleva de voz {got[0]:.0f}, de música {got[1]:.0f}, de ambiente {got[2]:.0f}', flush=True)
    sf.write(k + '.wav', x, R, subtype='FLOAT'); subprocess.run(['afconvert', '-f', 'm4af', '-d', 'aac', '-b', '128000', k + '.wav', k + '.m4a'], check=True)
    c = base64.b64encode(open(k + '.m4a', 'rb').read()).decode(); print(f'S:SONIDO {where}-{k}')
    for i in range(0, len(c), 60000): print('S:' + c[i:i + 60000])
print('S:FIN', flush=True)

# La versión de 105 MB para el chip de Apple: ¿da lo mismo y cuánto tarda?
repo, rev = 'jenila-ai/htdemucs-coreml', '8e0727d227c57d7eaa1b4a23b814209879dcff9c'
for name, to in (('manifest.json', 'Manifest.json'), ('.mlmodel', 'Data/com.apple.CoreML/model.mlmodel'), ('weight.bin', 'Data/com.apple.CoreML/weights/weight.bin')):
    name = 'htdemucs_core' + ('' if name[0] == '.' else '_') + name; os.makedirs(os.path.dirname('h.mlpackage/' + to), exist_ok=True)
    os.replace(os.path.realpath(hf_hub_download(repo, name, revision=rev)), 'h.mlpackage/' + to)
w = torch.from_numpy(np.stack([soxr.resample(mix, R, SR)[:343980]] * 2).astype('f4'))[None]; w = w / w.std()
with torch.inference_mode():
    want = core(w); z = core._spec(w); mag = core._magnitude(z); mean, std = mag.mean((1, 2, 3), keepdim=True), mag.std((1, 2, 3), keepdim=True); wm, ws = w.mean((1, 2), keepdim=True), w.std((1, 2), keepdim=True)
    given = {'x': ((mag - mean) / (1e-5 + std)).numpy(), 'xt': ((w - wm) / (1e-5 + ws)).numpy()}
    for unit in ('CPU_ONLY', 'CPU_AND_GPU', 'ALL'):
        try:
            model = ct.models.MLModel('h.mlpackage', compute_units=ct.ComputeUnit[unit]); model.predict(given); began = time.time(); r = model.predict(given); took = time.time() - began
            got = core._ispec(core._mask(z, torch.from_numpy(r['spec']).float() * std[:, None] + mean[:, None]), 343980) + torch.from_numpy(r['wave']).float() * ws[:, None] + wm[:, None]
            print(f'CASO Core ML {unit}: {10 * torch.log10(((got - want) ** 2).mean() / (want ** 2).mean()):.0f} dB, {took:.2f} s por 7,8 s', flush=True)
        except Exception as problem: print('CASO Core ML', unit, 'falla', str(problem)[:300], flush=True)
