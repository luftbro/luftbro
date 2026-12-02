"""The order HEVC pictures are shown in, read from their slice headers.

An MP4 says when each frame is shown through composition offsets (ctts, or
per sample in a fragment's trun). Some files lose them in a remux: every
frame's presentation time then equals its decode time, and a player that
trusts the container (AVPlayer does) shows B-frames in decode order, which
looks like the picture jerking back and forth. The bitstream still knows the
right order: each picture's picture order count (POC), from its first slice
header and the parameter sets (H.265 sections 7.3 and 8.3.1).
"""

IDR_W_RADL, IDR_N_LP = 19, 20
VPS, SPS, PPS = 32, 33, 34


class BitReader:
    def __init__(self, data):
        self.data = data
        self.pos = 0

    def u(self, n):
        value = 0
        for _ in range(n):
            byte = self.pos >> 3
            if byte >= len(self.data):
                raise ValueError("truncated")
            value = (value << 1) | ((self.data[byte] >> (7 - (self.pos & 7))) & 1)
            self.pos += 1
        return value

    def ue(self):
        zeros = 0
        while self.u(1) == 0:
            zeros += 1
            if zeros > 31:
                raise ValueError("bad Exp-Golomb code")
        return (1 << zeros) - 1 + self.u(zeros)

    def skip(self, n):
        self.pos += n


def rbsp(nal, limit=None):
    """A NAL unit's payload without its two header bytes and without the
    emulation prevention bytes (00 00 03 -> 00 00)."""
    data = nal[2:limit] if limit else nal[2:]
    out = bytearray()
    zeros = 0
    for b in data:
        if zeros >= 2 and b == 3:
            zeros = 0
            continue
        out.append(b)
        zeros = zeros + 1 if b == 0 else 0
    return bytes(out)


def _profile_tier_level(r, max_sub_layers_minus1):
    r.skip(96)                              # general profile, tier and level
    present = [(r.u(1), r.u(1)) for _ in range(max_sub_layers_minus1)]
    if max_sub_layers_minus1 > 0:
        r.skip(2 * (8 - max_sub_layers_minus1))
    for profile, level in present:
        r.skip((88 if profile else 0) + (8 if level else 0))


def parse_sps(nal):
    r = BitReader(rbsp(nal, 200))
    r.skip(4)                               # sps_video_parameter_set_id
    max_sub_layers_minus1 = r.u(3)
    r.skip(1)
    _profile_tier_level(r, max_sub_layers_minus1)
    sps_id = r.ue()
    separate_planes = r.u(1) if r.ue() == 3 else 0
    r.ue()
    r.ue()                                  # width, height
    if r.u(1):                              # conformance window
        for _ in range(4):
            r.ue()
    r.ue()
    r.ue()                                  # bit depths
    lsb_bits = r.ue() + 4
    all_layers = r.u(1)
    reorder = 0
    for _ in range(0 if all_layers else max_sub_layers_minus1, max_sub_layers_minus1 + 1):
        r.ue()
        reorder = r.ue()                    # the highest sub-layer's comes last
        r.ue()
    return sps_id, {"lsb_bits": lsb_bits, "separate_planes": separate_planes, "reorder": reorder}


def parse_pps(nal):
    r = BitReader(rbsp(nal, 32))
    pps_id = r.ue()
    sps_id = r.ue()
    r.skip(1)                               # dependent_slice_segments_enabled_flag
    output_flag = r.u(1)
    extra_bits = r.u(3)
    return pps_id, {"sps": sps_id, "output_flag": output_flag, "extra_bits": extra_bits}


def hvcc_arrays(hvcc):
    """(NAL length size, parameter set NAL units) from an hvcC box body."""
    length_size = (hvcc[21] & 3) + 1
    nals = []
    pos = 23
    for _ in range(hvcc[22]):
        count = int.from_bytes(hvcc[pos + 1:pos + 3], "big")
        pos += 3
        for _ in range(count):
            size = int.from_bytes(hvcc[pos:pos + 2], "big")
            nals.append(hvcc[pos + 2:pos + 2 + size])
            pos += 2 + size
    return length_size, nals


class Pictures:
    """The parameter sets of one HEVC track, kept up to date from the samples
    (in-band ones, as hev1 allows), and the POC of each picture."""

    def __init__(self, hvcc):
        self.length_size, nals = hvcc_arrays(hvcc)
        self.sps = {}
        self.pps = {}
        for nal in nals:
            self._parameter_set(nal)
        if not self.sps or not self.pps:
            raise ValueError("no parameter sets")

    @property
    def reorder(self):
        """How many frames may come before another in decode order but after
        it on screen."""
        return max(s["reorder"] for s in self.sps.values())

    def _parameter_set(self, nal):
        kind = (nal[0] >> 1) & 0x3F
        if kind == SPS:
            sps_id, info = parse_sps(nal)
            self.sps[sps_id] = info
        elif kind == PPS:
            pps_id, info = parse_pps(nal)
            self.pps[pps_id] = info

    def picture(self, sample):
        """(NAL type, temporal id, POC LSB, MaxPicOrderCntLsb) of a sample's
        first slice."""
        n = self.length_size
        pos = 0
        while pos + n <= len(sample):
            size = int.from_bytes(sample[pos:pos + n], "big")
            nal = sample[pos + n:pos + n + size]
            pos += n + size
            if len(nal) < 3:
                continue
            kind = (nal[0] >> 1) & 0x3F
            if kind in (SPS, PPS):
                self._parameter_set(nal)
            if kind >= VPS:
                continue
            r = BitReader(rbsp(nal, 48))
            if not r.u(1):
                raise ValueError("a picture starts with a dependent slice")
            if 16 <= kind <= 23:
                r.skip(1)                   # no_output_of_prior_pics_flag
            pps = self.pps[r.ue()]
            sps = self.sps[pps["sps"]]
            r.skip(pps["extra_bits"])
            r.ue()                          # slice_type
            r.skip(pps["output_flag"] + 2 * sps["separate_planes"])
            lsb = 0 if kind in (IDR_W_RADL, IDR_N_LP) else r.u(sps["lsb_bits"])
            return kind, (nal[1] & 7) - 1, lsb, 1 << sps["lsb_bits"]
        raise ValueError("no slice in the sample")

    def pocs(self, samples):
        """POCs of consecutive pictures in decode order, the first a random
        access point (its POC MSB starts at zero, as after a seek)."""
        out = []
        prev = None                         # POC of the previous TemporalId 0 reference picture
        for sample in samples:
            kind, tid, lsb, max_lsb = self.picture(sample)
            if kind in (IDR_W_RADL, IDR_N_LP):
                poc = 0
            elif prev is None or 16 <= kind <= 18:  # BLA, or where decoding starts
                poc = lsb
            else:
                prev_lsb = prev & (max_lsb - 1)
                msb = prev - prev_lsb
                if lsb < prev_lsb and prev_lsb - lsb >= max_lsb // 2:
                    msb += max_lsb
                elif lsb > prev_lsb and lsb - prev_lsb > max_lsb // 2:
                    msb -= max_lsb
                poc = msb + lsb
            # RADL/RASL and sub-layer non-reference pictures don't anchor the MSB.
            if tid == 0 and kind not in (6, 7, 8, 9) and not (kind <= 14 and kind % 2 == 0):
                prev = poc
            out.append(poc)
        return out
