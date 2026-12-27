# Prueba desechable. python convert.py <escena.wav> <salida.mlpackage>
import sys, time, os, numpy as np, torch, soundfile as sf, soxr, coremltools as ct
from sorter import *
net = network(); masks = Masks(net).eval()
x, s = sf.read(sys.argv[1]); x = soxr.resample(x, s, SR)[4 * SR:4 * SR + LENGTH]
with torch.inference_mode():
    S = spectrum(x / np.sqrt(np.mean(x ** 2)) * .1); spec = torch.view_as_real(S).permute(2, 0, 1)[None].contiguous()
    t = time.time(); want = masks(spec).numpy(); print('PyTorch', round(time.time() - t, 1), 's por 12 s', flush=True)
    own = net.music(torch.as_tensor(sound(S, LENGTH))[None, None])[0, 0].numpy()
    mine = sound(S * torch.from_numpy(want[0, 2] + 1j * want[0, 3]), LENGTH)
    print('la red adaptada frente a la original: %.0f dB' % (10 * np.log10(np.mean((own - mine) ** 2) / np.mean(own ** 2))), flush=True)
    traced = torch.jit.trace(masks, spec, check_trace=False)
snr = lambda a, b: 10 * np.log10(np.mean((a - b) ** 2) / np.mean(b ** 2))
for name, precision in (('16', ct.precision.FLOAT16), ('32', ct.precision.FLOAT32)):
    t = time.time()
    m = ct.convert(traced, inputs=[ct.TensorType('mix', shape=spec.shape)], outputs=[ct.TensorType('masks')], minimum_deployment_target=ct.target.macOS15,
                   compute_precision=precision, compute_units=ct.ComputeUnit.CPU_ONLY)
    path = sys.argv[2] + '/SoundTypes%s.mlpackage' % name; m.save(path)
    size = sum(os.path.getsize(os.path.join(d, f)) for d, _, fs in os.walk(path) for f in fs) / 1e6
    print('Core ML', name, 'bits:', round(size, 1), 'MB, convertido en', round(time.time() - t), 's', flush=True)
    for unit in (ct.ComputeUnit.CPU_ONLY, ct.ComputeUnit.CPU_AND_GPU):
        try:
            q = ct.models.MLModel(path, compute_units=unit); q.predict({'mix': spec.numpy()}); t = time.time(); got = q.predict({'mix': spec.numpy()})['masks']
            print('  ', unit.name, 'diferencia %.0f dB,' % snr(got, want), round(time.time() - t, 2), 's por 12 s', flush=True)
        except Exception as e: print('  ', unit.name, 'FALLA', str(e)[:300], flush=True)
