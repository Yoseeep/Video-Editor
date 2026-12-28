# Lo que comparten la conversión y las medidas: la red, sin la transformada, y cómo se le da el sonido.
import copy, sys, numpy as np, torch, torch.nn as nn, torch.nn.functional as F
sys.path.insert(0, 'TIGER')
SR, WIN, HOP, LENGTH, FRAMES = 44100, 2048, 512, 529200, 1034
KINDS = ['gente', 'musica', 'ruidos']

# Con números fijos, no calculados al trazar: si no, la conversión los guarda mal.
def pool(x, output_size):   # igual que adaptive_avg_pool1d
    n, m = int(x.shape[-1]), int(output_size)
    if n == m: return x
    w = np.zeros((n, m), 'f4')
    for i in range(m):
        a, b = i * n // m, -((-(i + 1) * n) // m); w[a:b, i] = 1 / (b - a)
    return torch.matmul(x, torch.from_numpy(w))
def stretch(x, size, mode):   # igual que interpolate con «nearest»
    n = int(x.shape[-1]); size = int(size)
    if n == size: return x
    return torch.index_select(x, -1, torch.from_numpy(np.arange(size, dtype='i4') * n // size))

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

class Front(nn.Module):
    """Espectro [1, 2, 1025, 1034] a 57 bandas [1, 132, 57, 1034]."""
    def __init__(self, net): super().__init__(); self.BN, self.widths = net.BN, [int(w) for w in net.band_width]
    def forward(self, spec):
        at, bands = 0, []
        for norm, w in zip(self.BN, self.widths): bands.append(norm(spec[:, :, at:at + w].reshape(1, 2 * w, FRAMES))); at += w
        return torch.stack(bands, 2)
# El bloque que se repite 8 veces con los mismos pesos: basta con convertirlo una.
# El original da cada banda o cada instante como un caso aparte de una convolución de una dimensión, y eso en Core ML es muy lento.
# Aquí van todos juntos en una convolución de dos, con los mismos pesos: [1, canales, casos, largo].
class Wide(nn.Module):
    def __init__(self, conv):
        super().__init__(); self.weight, self.bias = nn.Parameter(conv.weight.data.unsqueeze(2)), None if conv.bias is None else nn.Parameter(conv.bias.data)
        self.how = dict(stride=(1, conv.stride[0]), padding=(0, conv.padding[0]), dilation=(1, conv.dilation[0]), groups=conv.groups)
    def forward(self, x): return F.conv2d(x, self.weight, self.bias, **self.how)
class Level(nn.Module):   # GroupNorm(1): cada caso por su cuenta
    def __init__(self, norm): super().__init__(); self.weight, self.bias, self.eps = nn.Parameter(norm.weight.data[None, :, None, None]), nn.Parameter(norm.bias.data[None, :, None, None]), norm.eps
    def forward(self, x):
        x = x - x.mean((1, 3), keepdim=True)
        return x * torch.rsqrt((x * x).mean((1, 3), keepdim=True) + self.eps) * self.weight + self.bias
def widen(module):
    for name, child in module.named_children():
        if isinstance(child, nn.Conv1d): setattr(module, name, Wide(child))
        elif isinstance(child, nn.GroupNorm): setattr(module, name, Level(child))
        elif isinstance(child, nn.Dropout): setattr(module, name, nn.Identity())
        else: widen(child)
    return module
class Pyramid(nn.Module):
    """UConvBlock, con los casos juntos."""
    def __init__(self, block): super().__init__(); self.b = widen(copy.deepcopy(block))
    def join(self, m, near, far):
        n = near.shape[-1]
        return m.local_embedding(near) * stretch(torch.sigmoid(m.global_act(far)), n, 'nearest') + stretch(m.global_embedding(far), n, 'nearest')
    def forward(self, x):
        b = self.b; levels = [b.spp_dw[0](b.proj_1x1(x))]
        for k in range(1, b.depth): levels.append(b.spp_dw[k](levels[-1]))
        whole = b.globalatt(sum(pool(v, levels[-1].shape[-1]) for v in levels))
        fused = [self.join(m, v, whole) for m, v in zip(b.loc_glo_fus, levels)]
        y = fused[b.depth - 3]
        for i in range(b.depth - 2, -1, -1): y = self.join(b.last_layer[i], fused[i], y)
        return b.res_conv(y) + x
class Step(nn.Module):
    """Una vuelta: mira cada instante a lo largo de las 57 bandas y luego cada banda a lo largo del tiempo."""
    def __init__(self, net):
        super().__init__(); r = net.separator; self.freq, self.time, self.join = Pyramid(r.freq_path[0]), Pyramid(r.frame_path[0]), r.concat_block
        self.f1, self.f2, self.t1, self.t2 = r.freq_path[1], r.freq_path[2], r.frame_path[1], r.frame_path[2]
    def across(self, x): return self.f2(self.f1(self.freq(x.permute(0, 1, 3, 2)))).permute(0, 1, 3, 2) + x
    def along(self, z): return self.t2(self.t1(self.time(z))) + z
    def forward(self, x, start): return self.along(self.across(self.join(x + start)))
class First(nn.Module):
    """Espectro a la primera vuelta ya dada, y lo que se suma en todas."""
    def __init__(self, net): super().__init__(); self.front, self.step = Front(net), Step(net)
    def forward(self, spec): a = self.front(spec); return self.step.along(self.step.across(a)), a
class Half(nn.Module):
    def __init__(self, step, which): super().__init__(); self.step, self.which = step, which
    def forward(self, x): return getattr(self.step, self.which)(x)
class Back(nn.Module):
    """Bandas a la máscara compleja de cada tipo [3, 2, 1025, 1034], en el orden de KINDS."""
    def __init__(self, net): super().__init__(); self.mask, self.widths, self.n = net.mask, [int(w) for w in net.band_width], net.num_output
    def forward(self, y):
        parts = []
        for i, w in enumerate(self.widths):
            o = self.mask[i](y[:, :, i]).reshape(4, self.n, w, FRAMES); m = o[0:2] * torch.sigmoid(o[2:4]); total = m.sum(1)
            re = m[0] - ((total[0] - 1) / self.n).unsqueeze(0); im = m[1] - (total[1] / self.n).unsqueeze(0)
            parts.append(torch.stack([torch.stack([re[k], im[k]]) for k in (2, 0, 1)]))
        return torch.cat(parts, 2)
def ratio(m): p = abs(m) ** 2; return p / (p.sum(0) + 1e-9)
# Qué hacer con las 3 redes, cada una entrenada para un tipo pero capaz de dar los tres.
RECIPES = {'tres-directo': lambda m: m[range(3), range(3)], 'tres-reparto': lambda m: ratio(m[range(3), range(3)]),
           'red-gente': lambda m: ratio(m[0]), 'red-musica': lambda m: ratio(m[1]), 'red-ruidos': lambda m: ratio(m[2]), 'media': lambda m: ratio(m.mean(0))}
window = torch.hann_window(WIN)
def spectrum(x): return torch.stft(torch.as_tensor(x, dtype=torch.float32), WIN, HOP, window=window, return_complex=True)
def sound(S, n): return torch.istft(S, WIN, HOP, window=window, length=n).numpy()
def sort(x, masks, step=8):
    """Reparte `x` (mono, 44,1 kHz) con cada receta: {receta: [gente, musica, ruidos]}."""
    hop = step * SR; fade = LENGTH - hop; n = len(x); pad = np.concatenate([np.zeros(fade), x, np.zeros(LENGTH)])
    ramp = np.sin(np.linspace(0, np.pi / 2, fade)) ** 2; w = np.ones(LENGTH); w[:fade] = ramp; w[-fade:] = 1 - ramp
    out = {r: np.zeros((3, len(pad))) for r in RECIPES}
    for at in range(0, n + fade, hop):
        part = pad[at:at + LENGTH]; level = np.sqrt(np.mean(part ** 2))
        if level < 1e-6: continue
        S = spectrum(part); m = np.asarray(masks(torch.view_as_real(S / level * .1).permute(2, 0, 1)[None].contiguous().numpy()), dtype='f4')
        m = m[:, :, 0] + 1j * m[:, :, 1]
        for r, recipe in RECIPES.items(): out[r][:, at:at + LENGTH] += sound(S * torch.from_numpy(recipe(m).astype('c8')), LENGTH) * w
    return {r: o[:, fade:fade + n] for r, o in out.items()}
