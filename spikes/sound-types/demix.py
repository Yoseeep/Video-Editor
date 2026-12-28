# Prueba desechable: HTDemucs a Core ML, solo la suma de batería, bajo y otros. python demix.py <escena.wav> <salida>
import os, subprocess, sys, time, numpy as np, coremltools as ct
if sys.argv[1] == 'comprobar':   # en un proceso aparte, porque Core ML a veces se cae al cargar
    path, unit = sys.argv[2:]; data = dict(np.load('d.npz')); want = {k: data.pop(k) for k in ('spec', 'wave')}; t = time.time()
    model = ct.models.MLModel(path, compute_units=ct.ComputeUnit[unit]); got = model.predict(data); first = time.time() - t
    t = time.time(); [model.predict(data) for _ in range(3)]; t = (time.time() - t) / 3
    print(f'CASO {os.path.basename(path)} {unit}', {k: f'{10 * np.log10(np.mean((got[k] - v) ** 2) / np.mean(v ** 2) + 1e-20):.0f} dB' for k, v in want.items()}, f'{t:.2f} s por 7,8 s (la primera {first:.1f} s)', flush=True); sys.exit()
import math, torch, torch.nn as nn, torch.nn.functional as F, soundfile as sf, soxr
import coremltools.optimize.coreml as cto
from demucs.pretrained import get_model
core = get_model('htdemucs').models[0].eval(); N = 343980; out = sys.argv[2]; os.makedirs(out, exist_ok=True)
x, s = sf.read(sys.argv[1]); w = torch.from_numpy(np.stack([soxr.resample(x, s, 44100)[4 * 44100:][:N]] * 2).astype('f4'))[None]
def attention(self, query, key, value, need_weights=False, attn_mask=None, key_padding_mask=None, **_):
    h, e = self.num_heads, self.embed_dim; q, k, v = F.linear(query, self.in_proj_weight[:e], self.in_proj_bias[:e]), F.linear(key, self.in_proj_weight[e:2 * e], self.in_proj_bias[e:2 * e]), F.linear(value, self.in_proj_weight[2 * e:], self.in_proj_bias[2 * e:])
    q, k, v = [t.reshape(1, int(t.shape[1]), h, e // h).permute(0, 2, 1, 3) for t in (q, k, v)]
    y = torch.softmax(q @ k.transpose(-1, -2) / math.sqrt(e // h), -1) @ v
    return self.out_proj(y.permute(0, 2, 1, 3).reshape(1, -1, e)), None
real = nn.MultiheadAttention.forward
class Music(nn.Module):
    """El centro de la red, sin la transformada ni la normalización. [1,4,2048,336] y [1,2,343980], iguales a la entrada."""
    def __init__(self, n): super().__init__(); self.n = n
    def forward(self, x, xt):
        n, skips, skipt, long, longt = self.n, [], [], [], []
        for i, encode in enumerate(n.encoder):
            long.append(int(x.shape[-1])); longt.append(int(xt.shape[-1])); xt = n.tencoder[i](xt); skipt.append(xt); x = encode(x, None)
            if i == 0: x = x + n.freq_emb_scale * n.freq_emb.weight.t()[None, :, :, None]
            skips.append(x)
        c, f = int(x.shape[1]), int(x.shape[2])
        x = n.channel_upsampler(x.reshape(1, c, -1)).reshape(1, n.bottom_channels, f, -1); xt = n.channel_upsampler_t(xt)
        x, xt = n.crosstransformer(x, xt)
        x = n.channel_downsampler(x.reshape(1, n.bottom_channels, -1)).reshape(1, c, f, -1); xt = n.channel_downsampler_t(xt)
        for i, decode in enumerate(n.decoder):
            x, _ = decode(x, skips.pop(), long.pop()); xt, _ = n.tdecoder[i](xt, skipt.pop(), longt.pop())
        return x.reshape(4, 4, 2048, 336)[:3].sum(0, keepdim=True), xt.reshape(4, 2, N)[:3].sum(0, keepdim=True)
print('CASO capas', len(core.encoder), len(core.tencoder), len(core.decoder), len(core.tdecoder), 'fondo', core.bottom_channels, [e.empty for e in core.tencoder], 'fuentes', core.sources, 'parámetros', sum(p.numel() for p in core.parameters()) / 1e6)
with torch.inference_mode():
    t = time.time(); want = core(w)[0, :3].sum(0); print(f'CASO PyTorch {time.time() - t:.1f} s por 7,8 s', flush=True)
    z = core._spec(w); mag = core._magnitude(z); mean, std = mag.mean(), mag.std(); wm, ws = w.mean(), w.std(); a, b = (mag - mean) / (1e-5 + std), (w - wm) / (1e-5 + ws)
    nn.MultiheadAttention.forward = attention; net = Music(core).eval(); y, yt = net(a, b)
    def whole(y, yt): return (core._ispec(core._mask(z, (y * std + 3 * mean)[None]), N)[0, 0] + yt[0] * ws + 3 * wm)
    print(f'CASO mi versión contra la original: {10 * torch.log10(((whole(y, yt) - want) ** 2).mean() / (want ** 2).mean()):.0f} dB', flush=True)
    np.savez('d.npz', x=a.numpy(), xt=b.numpy(), spec=y.numpy(), wave=yt.numpy())
    traced = torch.jit.trace(net, (a, b), check_trace=False)
    def test(path):
        size = sum(os.path.getsize(os.path.join(d, f)) for d, _, fs in os.walk(path) for f in fs) / 1e6; print(f'CASO {path}: {size:.0f} MB', flush=True)
        for unit in ('CPU_ONLY', 'CPU_AND_GPU', 'ALL'):
            r = subprocess.run([sys.executable, 'demix.py', 'comprobar', path, unit])
            if r.returncode: print(f'CASO {path} {unit} se cae ({r.returncode})', flush=True)
    for name, precision in (('16', ct.precision.FLOAT16),):
        t = time.time(); model = ct.convert(traced, inputs=[ct.TensorType('x', shape=a.shape, dtype=np.float32), ct.TensorType('xt', shape=b.shape, dtype=np.float32)], outputs=[ct.TensorType('spec', dtype=np.float32), ct.TensorType('wave', dtype=np.float32)], minimum_deployment_target=ct.target.macOS15, compute_precision=precision, skip_model_load=True)
        path = f'{out}/musica{name}.mlpackage'; model.save(path); print(f'CASO convertido en {time.time() - t:.0f} s', flush=True); test(path)
        if name == '16':
            small = cto.linear_quantize_weights(model, cto.OptimizationConfig(global_config=cto.OpLinearQuantizerConfig(mode='linear_symmetric', granularity='per_channel')))
            path = f'{out}/musica8.mlpackage'; small.save(path); test(path)
