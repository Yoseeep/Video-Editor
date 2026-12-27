# Prueba desechable. python convert.py <escena.wav> <carpeta de salida>
import sys, time, os, subprocess, numpy as np, coremltools as ct
if sys.argv[1] == 'comprobar':   # en un proceso aparte, porque Core ML a veces se cae al cargar
    path, unit = sys.argv[2:]; data = dict(np.load('caso.npz')); want = data.pop('want'); t = time.time()
    model = ct.models.MLModel(path, compute_units=ct.ComputeUnit[unit]); got = list(model.predict(data).values())[0]; first = time.time() - t
    t = time.time(); model.predict(data); t = time.time() - t
    print(f'{unit} {10 * np.log10(np.mean((got - want) ** 2) / np.mean(want ** 2) + 1e-20):.0f} dB, {t:.2f} s (la primera {first:.1f} s)', flush=True); sys.exit()
import torch, soundfile as sf, soxr
from sorter import *
nets = pieces(network()); out = sys.argv[2]
x, s = sf.read(sys.argv[1]); x = soxr.resample(x, s, SR)[4 * SR:4 * SR + LENGTH]
S = spectrum(x / np.sqrt(np.mean(x ** 2)) * .1); spec = torch.view_as_real(S).permute(2, 0, 1)[None].contiguous()
F32, F16 = ct.precision.FLOAT32, ct.precision.FLOAT16
size = lambda path: sum(os.path.getsize(os.path.join(d, f)) for d, _, fs in os.walk(path) for f in fs) / 1e6
total = 0
with torch.inference_mode():
    for kind, (front, across, along, join, back) in nets.items():
        a = front(spec); z = across(a); y = along(z); following = join(y, a); mask = back(y)
        for part, net, given, name, want, precision in (('front', front, {'mix': spec}, 'x', a, F32), ('across', across, {'x': a}, 'z', z, F32), ('along', along, {'z': z}, 'y', y, F32),
                                                        ('join', join, {'y': y, 'start': a.clone()}, 'next', following, F32), ('back', back, {'y': y}, 'mask', mask, F16)):
            t = time.time(); path = f'{out}/{kind}-{part}.mlpackage'
            ct.convert(torch.jit.trace(net, tuple(given.values()), check_trace=False), inputs=[ct.TensorType(n, shape=v.shape) for n, v in given.items()], outputs=[ct.TensorType(name)],
                       minimum_deployment_target=ct.target.macOS15, compute_precision=precision, skip_model_load=True).save(path)
            total += size(path); print(f'{kind} {part}: {size(path):.1f} MB, convertido en {time.time() - t:.0f} s, dB:', flush=True)
            np.savez('caso.npz', want=want.numpy(), **{n: v.numpy() for n, v in given.items()})
            for unit in ('CPU_ONLY', 'CPU_AND_GPU') if kind == 'gente' else ('CPU_ONLY',):
                r = subprocess.run([sys.executable, 'convert.py', 'comprobar', path, unit])
                if r.returncode: print(f'dB: {kind} {part} {unit} se cae ({r.returncode})', flush=True)
print(f'peso total {total:.1f} MB', flush=True)
