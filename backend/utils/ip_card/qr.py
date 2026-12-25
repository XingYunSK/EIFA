"""Compact, zero-dependency ISO/IEC 18004 QR Code encoder (Byte mode, ECC M, V1–V10).

Supports up to 213 UTF-8 bytes, covering all ``/u/{handle}`` and
``/u/{handle}?pass=<token>`` URLs for both inline SSR SVG and Flutter CustomPaint.
"""

from __future__ import annotations

from dataclasses import dataclass
from xml.sax.saxutils import escape as xml_escape


@dataclass(frozen=True)
class _VersionSpec:
    version: int
    total_data_cw: int
    ec_cw_per_block: int
    group1_blocks: int
    group1_data_cw: int
    group2_blocks: int
    group2_data_cw: int
    alignment_coords: tuple[int, ...]


# ISO/IEC 18004 Table 9 (Error Correction Level M, Versions 1..10)
_VERSIONS_M: tuple[_VersionSpec, ...] = (
    _VersionSpec(1, 16, 10, 1, 16, 0, 0, ()),
    _VersionSpec(2, 28, 16, 1, 28, 0, 0, (6, 18)),
    _VersionSpec(3, 44, 26, 1, 44, 0, 0, (6, 22)),
    _VersionSpec(4, 64, 18, 2, 32, 0, 0, (6, 26)),
    _VersionSpec(5, 86, 24, 2, 43, 0, 0, (6, 30)),
    _VersionSpec(6, 108, 16, 4, 27, 0, 0, (6, 34)),
    _VersionSpec(7, 124, 18, 4, 31, 0, 0, (6, 22, 38)),
    _VersionSpec(8, 154, 22, 2, 38, 2, 39, (6, 24, 42)),
    _VersionSpec(9, 182, 22, 3, 36, 2, 37, (6, 26, 46)),
    _VersionSpec(10, 216, 26, 4, 43, 1, 44, (6, 28, 50)),
)

# Precompute GF(256) log/antilog tables with primitive polynomial 0x11D.
_GF_EXP = [0] * 512
_GF_LOG = [0] * 256
_val = 1
for _i in range(255):
    _GF_EXP[_i] = _val
    _GF_LOG[_val] = _i
    _val <<= 1
    if _val & 0x100:
        _val ^= 0x11D
for _i in range(255, 512):
    _GF_EXP[_i] = _GF_EXP[_i - 255]


def _gf_mul(a: int, b: int) -> int:
    if a == 0 or b == 0:
        return 0
    return _GF_EXP[_GF_LOG[a] + _GF_LOG[b]]


def _rs_generator(degree: int) -> list[int]:
    poly = [1]
    for i in range(degree):
        root = _GF_EXP[i]
        nxt = [0] * (len(poly) + 1)
        for j, coef in enumerate(poly):
            nxt[j] ^= coef
            nxt[j + 1] ^= _gf_mul(coef, root)
        poly = nxt
    return poly


def _rs_remainder(data: list[int], ec_len: int) -> list[int]:
    gen = _rs_generator(ec_len)
    buf = list(data) + [0] * ec_len
    for i in range(len(data)):
        factor = buf[i]
        if factor != 0:
            for j in range(1, len(gen)):
                buf[i + j] ^= _gf_mul(gen[j], factor)
    return buf[len(data) :]


def _select_version(byte_len: int) -> _VersionSpec:
    for spec in _VERSIONS_M:
        count_bits = 8 if spec.version <= 9 else 16
        needed_bits = 4 + count_bits + byte_len * 8
        needed_cw = (needed_bits + 7) // 8
        if needed_cw <= spec.total_data_cw:
            return spec
    raise ValueError(f'QR payload too long ({byte_len} bytes); max supported is 213 bytes')


def _encode_codewords(payload: bytes, spec: _VersionSpec) -> list[int]:
    bits: list[int] = []

    def _push(value: int, width: int) -> None:
        for shift in range(width - 1, -1, -1):
            bits.append((value >> shift) & 1)

    _push(0b0100, 4)  # Byte mode indicator
    count_bits = 8 if spec.version <= 9 else 16
    _push(len(payload), count_bits)
    for b in payload:
        _push(b, 8)

    capacity_bits = spec.total_data_cw * 8
    terminator_len = min(4, capacity_bits - len(bits))
    _push(0, terminator_len)
    while len(bits) % 8 != 0:
        bits.append(0)

    data_cw: list[int] = []
    for i in range(0, len(bits), 8):
        byte = 0
        for b in bits[i : i + 8]:
            byte = (byte << 1) | b
        data_cw.append(byte)

    pad_bytes = (0xEC, 0x11)
    pad_idx = 0
    while len(data_cw) < spec.total_data_cw:
        data_cw.append(pad_bytes[pad_idx & 1])
        pad_idx += 1

    # Split into RS blocks.
    data_blocks: list[list[int]] = []
    ec_blocks: list[list[int]] = []
    offset = 0
    for _ in range(spec.group1_blocks):
        block = data_cw[offset : offset + spec.group1_data_cw]
        offset += spec.group1_data_cw
        data_blocks.append(block)
        ec_blocks.append(_rs_remainder(block, spec.ec_cw_per_block))
    for _ in range(spec.group2_blocks):
        block = data_cw[offset : offset + spec.group2_data_cw]
        offset += spec.group2_data_cw
        data_blocks.append(block)
        ec_blocks.append(_rs_remainder(block, spec.ec_cw_per_block))

    # Interleave data codewords, then EC codewords.
    interleaved: list[int] = []
    max_data = max(len(b) for b in data_blocks)
    for i in range(max_data):
        for block in data_blocks:
            if i < len(block):
                interleaved.append(block[i])
    for i in range(spec.ec_cw_per_block):
        for ec in ec_blocks:
            interleaved.append(ec[i])
    return interleaved


def _bch_remainder(value: int, poly: int, poly_deg: int) -> int:
    while value.bit_length() - 1 >= poly_deg:
        value ^= poly << (value.bit_length() - 1 - poly_deg)
    return value


def _format_bits(mask: int) -> int:
    # ECC Level M => 00
    data = (0b00 << 3) | mask
    rem = _bch_remainder(data << 10, 0x537, 10)
    return ((data << 10) | rem) ^ 0x5412


def _version_bits(version: int) -> int:
    rem = _bch_remainder(version << 12, 0x1F25, 12)
    return (version << 12) | rem


def _build_base_matrix(spec: _VersionSpec) -> tuple[list[list[int]], list[list[bool]]]:
    size = 17 + 4 * spec.version
    grid = [[0] * size for _ in range(size)]
    reserved = [[False] * size for _ in range(size)]

    def _set_func(r: int, c: int, dark: int) -> None:
        grid[r][c] = dark
        reserved[r][c] = True

    def _place_finder(top: int, left: int) -> None:
        for dr in range(-1, 8):
            for dc in range(-1, 8):
                r, c = top + dr, left + dc
                if not (0 <= r < size and 0 <= c < size):
                    continue
                if 0 <= dr <= 6 and 0 <= dc <= 6:
                    dark = 1 if (dr in (0, 6) or dc in (0, 6) or (2 <= dr <= 4 and 2 <= dc <= 4)) else 0
                else:
                    dark = 0
                _set_func(r, c, dark)

    _place_finder(0, 0)
    _place_finder(0, size - 7)
    _place_finder(size - 7, 0)

    # Timing patterns.
    for i in range(8, size - 8):
        dark = 1 if i % 2 == 0 else 0
        _set_func(6, i, dark)
        _set_func(i, 6, dark)

    # Alignment patterns (skip corners overlapping finder patterns).
    coords = spec.alignment_coords
    for r_center in coords:
        for c_center in coords:
            if (
                (r_center <= 8 and c_center <= 8)
                or (r_center <= 8 and c_center >= size - 9)
                or (r_center >= size - 9 and c_center <= 8)
            ):
                continue
            for dr in range(-2, 3):
                for dc in range(-2, 3):
                    dark = 1 if (abs(dr) == 2 or abs(dc) == 2 or (dr == 0 and dc == 0)) else 0
                    _set_func(r_center + dr, c_center + dc, dark)

    # Dark module.
    _set_func(size - 8, 8, 1)

    # Reserve format info cells.
    for i in range(9):
        if i != 6:
            reserved[8][i] = True
            reserved[i][8] = True
    for i in range(8):
        reserved[8][size - 1 - i] = True
        if i < 7:
            reserved[size - 1 - i][8] = True

    # Version info for V7+.
    if spec.version >= 7:
        vbits = _version_bits(spec.version)
        for i in range(18):
            bit = (vbits >> i) & 1
            a = size - 11 + (i % 3)
            b = i // 3
            _set_func(b, a, bit)
            _set_func(a, b, bit)

    return grid, reserved


def _apply_format_info(grid: list[list[int]], mask: int) -> None:
    """Write ISO/IEC 18004 15-bit format info (bit 14 MSB to bit 0 LSB) in both copies."""
    size = len(grid)
    fb = _format_bits(mask)

    # Top-left copy: bit 14 at (8,0) -> bit 0 at (0,8)
    tl_coords = (
        (8, 0),
        (8, 1),
        (8, 2),
        (8, 3),
        (8, 4),
        (8, 5),
        (8, 7),
        (8, 8),
        (7, 8),
        (5, 8),
        (4, 8),
        (3, 8),
        (2, 8),
        (1, 8),
        (0, 8),
    )
    for idx, (r, c) in enumerate(tl_coords):
        bit = (fb >> (14 - idx)) & 1
        grid[r][c] = bit

    # Secondary split copy (ISO/IEC 18004 Figure 19):
    # bits 0..6 along bottom-left column (size-1, 8) upward to (size-7, 8)
    for i in range(7):
        grid[size - 1 - i][8] = (fb >> i) & 1
    # bits 7..14 along top-right row (8, size-8) rightward to (8, size-1)
    for i in range(8):
        grid[8][size - 8 + i] = (fb >> (7 + i)) & 1


def _place_data_bits(grid: list[list[int]], reserved: list[list[bool]], codewords: list[int]) -> None:
    size = len(grid)
    bits: list[int] = []
    for cw in codewords:
        for shift in range(7, -1, -1):
            bits.append((cw >> shift) & 1)

    bit_idx = 0
    upward = True
    col = size - 1
    while col > 0:
        if col == 6:
            col -= 1
        rows = range(size - 1, -1, -1) if upward else range(size)
        for row in rows:
            for c in (col, col - 1):
                if not reserved[row][c]:
                    grid[row][c] = bits[bit_idx] if bit_idx < len(bits) else 0
                    bit_idx += 1
        upward = not upward
        col -= 2


def _mask_predicate(mask: int, r: int, c: int) -> bool:
    if mask == 0:
        return (r + c) % 2 == 0
    if mask == 1:
        return r % 2 == 0
    if mask == 2:
        return c % 3 == 0
    if mask == 3:
        return (r + c) % 3 == 0
    if mask == 4:
        return (r // 2 + c // 3) % 2 == 0
    if mask == 5:
        return ((r * c) % 2 + (r * c) % 3) == 0
    if mask == 6:
        return (((r * c) % 2) + ((r * c) % 3)) % 2 == 0
    return (((r + c) % 2) + ((r * c) % 3)) % 2 == 0


def _penalty_score(grid: list[list[int]]) -> int:
    size = len(grid)
    score = 0

    def _run_penalty(line: list[int]) -> int:
        p = 0
        run_len = 1
        for i in range(1, len(line)):
            if line[i] == line[i - 1]:
                run_len += 1
            else:
                if run_len >= 5:
                    p += 3 + (run_len - 5)
                run_len = 1
        if run_len >= 5:
            p += 3 + (run_len - 5)
        return p

    # Rule 1: runs of same color.
    for r in range(size):
        score += _run_penalty(grid[r])
    for c in range(size):
        score += _run_penalty([grid[r][c] for r in range(size)])

    # Rule 2: 2x2 blocks.
    for r in range(size - 1):
        for c in range(size - 1):
            v = grid[r][c]
            if v == grid[r][c + 1] == grid[r + 1][c] == grid[r + 1][c + 1]:
                score += 3

    # Rule 3: finder-like patterns.
    p1 = (1, 0, 1, 1, 1, 0, 1, 0, 0, 0, 0)
    p2 = (0, 0, 0, 0, 1, 0, 1, 1, 1, 0, 1)
    for r in range(size):
        row = grid[r]
        for c in range(size - 10):
            seg = tuple(row[c : c + 11])
            if seg == p1 or seg == p2:
                score += 40
    for c in range(size):
        col = [grid[r][c] for r in range(size)]
        for r in range(size - 10):
            seg = tuple(col[r : r + 11])
            if seg == p1 or seg == p2:
                score += 40

    # Rule 4: dark ratio balance.
    dark_count = sum(sum(row) for row in grid)
    total = size * size
    pct = (dark_count * 100) / total
    score += int(abs(pct - 50) // 5) * 10
    return score


def encode_qr_matrix(data: str, *, quiet_zone: int = 2) -> list[str]:
    """Encode UTF-8 [data] into a list of equal-length ``'0'``/``'1'`` row strings."""
    payload = (data or '').encode('utf-8')
    if not payload:
        payload = b' '
    spec = _select_version(len(payload))
    codewords = _encode_codewords(payload, spec)
    base_grid, reserved = _build_base_matrix(spec)
    _place_data_bits(base_grid, reserved, codewords)

    size = len(base_grid)
    best_grid: list[list[int]] | None = None
    best_score = 10**9
    for mask in range(8):
        cand = [row[:] for row in base_grid]
        for r in range(size):
            for c in range(size):
                if not reserved[r][c] and _mask_predicate(mask, r, c):
                    cand[r][c] ^= 1
        _apply_format_info(cand, mask)
        sc = _penalty_score(cand)
        if sc < best_score:
            best_score = sc
            best_grid = cand

    assert best_grid is not None
    qz = max(0, int(quiet_zone))
    if qz == 0:
        return [''.join('1' if cell else '0' for cell in row) for row in best_grid]
    full_w = size + 2 * qz
    pad_row = '0' * full_w
    border = '0' * qz
    rows = [pad_row] * qz
    for row in best_grid:
        rows.append(border + ''.join('1' if cell else '0' for cell in row) + border)
    rows.extend([pad_row] * qz)
    return rows


def render_qr_svg(
    data: str,
    *,
    size_px: int = 160,
    fg: str = '#141413',
    bg: str = '#FFFFFF',
    quiet_zone: int = 2,
) -> str:
    """Render a crisp inline SVG QR code for [data] with zero external assets."""
    matrix = encode_qr_matrix(data, quiet_zone=quiet_zone)
    n = len(matrix)
    paths: list[str] = []
    for r, row in enumerate(matrix):
        c = 0
        while c < n:
            if row[c] == '1':
                start = c
                while c < n and row[c] == '1':
                    c += 1
                width = c - start
                paths.append(f'M{start},{r}h{width}v1h-{width}z')
            else:
                c += 1
    d_attr = ''.join(paths)
    safe_fg = xml_escape(fg, {'"': '&quot;'})
    safe_bg = xml_escape(bg, {'"': '&quot;'})
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{int(size_px)}" height="{int(size_px)}" '
        f'viewBox="0 0 {n} {n}" shape-rendering="crispEdges" role="img" aria-label="QR code">'
        f'<rect width="{n}" height="{n}" fill="{safe_bg}"/>'
        f'<path d="{d_attr}" fill="{safe_fg}"/>'
        f'</svg>'
    )
