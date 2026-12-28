# Prueba desechable: la red con los casos juntos, ¿da lo mismo y cuánto tarda? python fast.py <escena.wav> <salida>
import base64, os, subprocess, sys, tarfile, time, numpy as np, coremltools as ct
if sys.argv[1] == 'comprobar':   # en un proceso aparte, porque Core ML a veces se cae al cargar
    path, unit = sys.argv[2:]; data = dict(np.load(path + '.npz')); want = data.pop('want'); t = time.time()
    model = ct.models.MLModel(path, compute_units=ct.ComputeUnit[unit]); got = list(model.predict(data).values())[0]; first = time.time() - t
    t = time.time(); [model.predict(data) for _ in range(3)]; t = (time.time() - t) / 3
    print(f'CASO {os.path.basename(path)} {unit} {10 * np.log10(np.mean((got - want) ** 2) / np.mean(want ** 2) + 1e-20):.0f} dB, {t:.2f} s (la primera {first:.1f} s)', flush=True); sys.exit()
import torch, soundfile as sf, soxr
from sorter import *
net = network().dialog; out = sys.argv[2]; os.makedirs(out, exist_ok=True)
x, s = sf.read(sys.argv[1]); x = soxr.resample(x, s, SR)[4 * SR:4 * SR + LENGTH]
S = spectrum(x / np.sqrt(np.mean(x ** 2)) * .1); spec = torch.view_as_real(S).permute(2, 0, 1)[None].contiguous()
snr = lambda a, b: float(10 * torch.log10(((a - b) ** 2).mean() / (b ** 2).mean()))
F32, F16 = ct.precision.FLOAT32, ct.precision.FLOAT16
with torch.inference_mode():
    front, step, back = Front(net).eval(), Step(net).eval(), Back(net).eval()
    a = front(spec); t = time.time(); z = step.across(a); y = step.along(z); print(f'CASO PyTorch: una vuelta en {time.time() - t:.2f} s', flush=True)
    t = time.time(); real = net.separator.freq_time_process(a, 1, 57, 132, FRAMES); print(f'CASO contra la original: {snr(y, real):.0f} dB; ella tarda {time.time() - t:.1f} s', flush=True)
    again = step(y, a); mask = back(again)
    for name, module, given, want, precision in (('front', front, {'mix': spec}, a, F32), ('across', Half(step, 'across'), {'x': a}, z, F32), ('along', Half(step, 'along'), {'x': z}, y, F32),
            ('step', step, {'x': y, 'start': a.clone()}, again, F32), ('step16', step, {'x': y, 'start': a.clone()}, again, F16), ('back', back, {'y': again}, mask, F16)):
        t = time.time(); path = f'{out}/{name}.mlpackage'
        ct.convert(torch.jit.trace(module, tuple(given.values()), check_trace=False), inputs=[ct.TensorType(n, shape=v.shape) for n, v in given.items()], outputs=[ct.TensorType('out')],
                   minimum_deployment_target=ct.target.macOS15, compute_precision=precision, skip_model_load=True).save(path)
        size = sum(os.path.getsize(os.path.join(d, f)) for d, _, fs in os.walk(path) for f in fs) / 1e6; print(f'CASO {name}: {size:.1f} MB, convertido en {time.time() - t:.0f} s', flush=True)
        np.savez(path + '.npz', want=want.numpy(), **{n: v.numpy() for n, v in given.items()})
        for unit in ('CPU_ONLY', 'CPU_AND_GPU', 'ALL'):
            r = subprocess.run([sys.executable, 'fast.py', 'comprobar', path, unit])
            if r.returncode: print(f'CASO {name} {unit} se cae ({r.returncode})', flush=True)
with tarfile.open('m.tgz', 'w:gz') as t:
    for n in ('front', 'across', 'along', 'step', 'back'): t.add(f'{out}/{n}.mlpackage', n + '.mlpackage')
c = base64.b64encode(open('m.tgz', 'rb').read()).decode(); print('S:SONIDO modelos')
for i in range(0, len(c), 60000): print('S:' + c[i:i + 60000])
print('S:FIN', flush=True)
