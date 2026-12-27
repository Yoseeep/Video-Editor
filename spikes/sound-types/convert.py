# Prueba desechable. python convert.py <escena.wav> <carpeta de salida>
import sys, time, os, numpy as np, torch, soundfile as sf, soxr, coremltools as ct
from sorter import *
whole = network(); nets = pieces(whole)
x, s = sf.read(sys.argv[1]); x = soxr.resample(x, s, SR)[4 * SR:4 * SR + LENGTH]; out = sys.argv[2]
snr = lambda a, b: 10 * np.log10(np.mean((a - b) ** 2) / np.mean(b ** 2))
S = spectrum(x / np.sqrt(np.mean(x ** 2)) * .1); spec = torch.view_as_real(S).permute(2, 0, 1)[None].contiguous(); want = []
F16, F32 = ct.precision.FLOAT16, ct.precision.FLOAT32
with torch.inference_mode():
    for kind, (front, block, back) in nets.items():
        t = time.time(); want.append(chain(front, block, back, spec).numpy()); print(kind, 'PyTorch', round(time.time() - t, 1), 's por 12 s', flush=True)
    own = whole.music(torch.as_tensor(sound(S, LENGTH))[None, None])[0, 0].numpy()
    mine = sound(S * torch.from_numpy(want[1][0, 0] + 1j * want[1][0, 1]), LENGTH)
    print('la red adaptada frente a la original: %.0f dB' % snr(mine, own), flush=True)
    for kind, (front, block, back) in nets.items():
        a = front(spec); y, _ = block(a, a)
        for part, net, inputs, outputs, precision in (('front', front, {'mix': spec}, ['x'], F32), ('block', block, {'x': a, 'start': a}, ['y', 'next'], F16), ('back', back, {'y': y}, ['mask'], F16)):
            t = time.time(); traced = torch.jit.trace(net, tuple(inputs.values()), check_trace=False)
            m = ct.convert(traced, inputs=[ct.TensorType(n, shape=v.shape) for n, v in inputs.items()], outputs=[ct.TensorType(n) for n in outputs],
                           minimum_deployment_target=ct.target.macOS15, compute_precision=precision, skip_model_load=True)
            m.save(f'{out}/{kind}-{part}.mlpackage'); print(kind, part, 'convertido en', round(time.time() - t), 's', flush=True)
print('peso', round(sum(os.path.getsize(os.path.join(d, f)) for d, _, fs in os.walk(out) for f in fs) / 1e6, 1), 'MB', flush=True)
want = np.concatenate(want, 1)
for unit in (ct.ComputeUnit.CPU_AND_GPU, ct.ComputeUnit.CPU_AND_NE):
    try:
        t = time.time(); masks = packaged(out, unit); masks(spec.numpy()); first = time.time() - t; t = time.time(); got = masks(spec.numpy())
        print(unit.name, 'diferencia', *('%s %.0f dB' % (k, snr(got[:, 2 * i:2 * i + 2], want[:, 2 * i:2 * i + 2])) for i, k in enumerate(KINDS)),
              '|', round(time.time() - t, 2), 's por 12 s, la primera vez', round(first, 1), flush=True)
    except Exception as e: print(unit.name, 'FALLA', str(e)[:300], flush=True)
