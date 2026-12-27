# Lo que comparten la conversión y las medidas: la red, sin la transformada, y cómo se le da el sonido.
import sys, numpy as np, torch, torch.nn as nn, torch.nn.functional as F
sys.path.insert(0, 'TIGER')
SR, WIN, HOP, LENGTH, FRAMES = 44100, 2048, 512, 529200, 1034
KINDS = ['gente', 'musica', 'ruidos']

def pool(x, output_size):   # igual que adaptive_avg_pool1d, con pesos fijos
    n, m = x.shape[-1], output_size
    if n == m: return x
    w = torch.zeros(n, m)
    for i in range(m):
        a, b = i * n // m, -((-(i + 1) * n) // m); w[a:b, i] = 1 / (b - a)
    return torch.matmul(x, w)
def stretch(x, size, mode):
    n = x.shape[-1]
    if n == size: return x
    return x[..., torch.arange(size) * n // size]

def network():
    # Sus paquetes cargan también lo de entrenar: aquí solo hacen falta tres archivos.
    import importlib, types
    for name in ('look2hear', 'look2hear.models', 'look2hear.layers'):
        sys.modules[name] = types.ModuleType(name); sys.modules[name].__path__ = ['TIGER/' + name.replace('.', '/')]
    for name in ('activations', 'normalizations'): setattr(sys.modules['look2hear.layers'], name, importlib.import_module('look2hear.layers.' + name))
    t = importlib.import_module('look2hear.models.tiger_dnr')
    class Functional:
        def __getattr__(self, name): return {'adaptive_avg_pool1d': pool, 'interpolate': stretch}.get(name) or getattr(F, name)
    t.F = Functional()
    return t.TIGERDNR.from_pretrained('JusperLee/TIGER-DnR', revision='b7a59560bbca10febbcd46fb01600f868e587f57').eval()

class Masks(nn.Module):
    """Espectro [1, 2, 1025, 1034] a la máscara compleja de cada tipo [1, 6, 1025, 1034]."""
    def __init__(self, whole):
        super().__init__(); self.nets = nn.ModuleList([whole.dialog, whole.music, whole.effect]); self.pick = [2, 0, 1]
    def forward(self, spec):
        out = []
        for net, k in zip(self.nets, self.pick):
            at, bands = 0, []
            for i, w in enumerate(net.band_width):
                w = int(w); bands.append(net.BN[i](spec[:, :, at:at + w].reshape(1, 2 * w, FRAMES))); at += w
            deep = net.separator(torch.stack(bands, 1)); parts = []
            for i, w in enumerate(net.band_width):
                w = int(w); o = net.mask[i](deep[:, i]).reshape(4, net.num_output, w, FRAMES)
                m = o[0:2] * torch.sigmoid(o[2:4]); total = m.sum(1)
                re = m[0, k] - (total[0] - 1) / net.num_output; im = m[1, k] - total[1] / net.num_output
                parts.append(torch.stack([re, im]))
            out.append(torch.cat(parts, 1))
        return torch.cat(out, 0).unsqueeze(0)

window = torch.hann_window(WIN)
def spectrum(x): return torch.stft(torch.as_tensor(x, dtype=torch.float32), WIN, HOP, window=window, return_complex=True)
def sound(S, n): return torch.istft(S, WIN, HOP, window=window, length=n).numpy()
def sort(x, masks, ratio, step=8):
    """Reparte `x` (mono, 44,1 kHz). `ratio`: usar la salida solo como proporción, para que las partes sumen el total."""
    hop = step * SR; fade = LENGTH - hop; n = len(x); pad = np.concatenate([np.zeros(fade), x, np.zeros(LENGTH)])
    ramp = np.sin(np.linspace(0, np.pi / 2, fade)) ** 2; w = np.ones(LENGTH); w[:fade] = ramp; w[-fade:] = 1 - ramp
    out = np.zeros((3, len(pad)))
    for at in range(0, n + fade, hop):
        part = pad[at:at + LENGTH]; level = np.sqrt(np.mean(part ** 2))
        if level < 1e-6: continue
        S = spectrum(part); m = np.asarray(masks(torch.view_as_real(S / level * .1).permute(2, 0, 1)[None].contiguous().numpy()), dtype='f4')[0]
        m = torch.from_numpy(m[0::2] + 1j * m[1::2]).to(torch.complex64)
        if ratio: p = m.abs() ** 2; m = (p / (p.sum(0) + 1e-9)).to(torch.complex64)
        out[:, at:at + LENGTH] += sound(S * m, LENGTH) * w
    return out[:, fade:fade + n]
