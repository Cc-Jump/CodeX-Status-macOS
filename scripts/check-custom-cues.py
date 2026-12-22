#!/usr/bin/env python3
"""Measure actual PCM and loudness, not a substitute for listening.

Usage: python3 scripts/check-custom-cues.py [installed Resources directory]
Requires numpy and ffmpeg. Does not play audio or show a glow.
"""
from pathlib import Path
import hashlib
import json
import re
import shutil
import subprocess
import sys
import wave
import numpy as np

EXPECTED = {'chime-breath-air-cue.wav', 'chime-starlit-drop.wav', 'chime-moon-arc.wav',
            'chime-distant-shore.wav', 'chime-crystal-attention.wav', 'chime-gravity-attention.wav'}
root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[1] / 'Sources/Chime4BreakfastApp/Resources/Sounds'
files = list(root.rglob('*.wav'))
assert len(files) == 6 and {p.name for p in files} == EXPECTED, 'Bundle must contain exactly the six approved custom WAVs'
ffmpeg = shutil.which('ffmpeg') or '/opt/homebrew/bin/ffmpeg'
results = []
for path in sorted(files):
    with wave.open(str(path)) as handle:
        assert (handle.getnchannels(), handle.getsampwidth(), handle.getframerate()) == (2, 2, 44100)
        data = np.frombuffer(handle.readframes(handle.getnframes()), '<i2').astype(float).reshape(-1, 2) / 32768
    assert np.max(np.abs(data)) < .26, 'Peak exceeds cue ceiling'
    assert np.max(np.abs(np.mean(data, axis=0))) < .0001, 'DC offset'
    assert np.all(data[0] == 0) and np.all(data[-1] == 0), 'Nonzero boundary can click'
    assert np.max(np.abs(np.diff(data, axis=0))) < .05, 'Abrupt waveform discontinuity'
    mono = data.mean(axis=1)
    power = np.abs(np.fft.rfft(mono * np.hanning(len(mono)))) ** 2
    frequencies = np.fft.rfftfreq(len(mono), 1 / 44100)
    high = float(10 * np.log10(max(1e-20, power[frequencies > 4000].sum() / power.sum())))
    # The FM attack has quiet harmonic energy above 4 kHz. This bounds excess
    # high-band energy; it alone does not classify a signal as noise/noise-free.
    assert high < -48, 'Unexpected high-frequency energy'
    result = subprocess.run([ffmpeg, '-hide_banner', '-nostats', '-i', str(path), '-af',
                             'loudnorm=I=-24:TP=-9:LRA=4:print_format=json', '-f', 'null', '-'],
                            check=True, capture_output=True, text=True)
    loudness = json.loads(re.findall(r'\{[^{}]+\}', result.stderr)[-1])
    integrated = float(loudness['input_i'])
    assert -24.75 < integrated < -23.65, 'Cues should have comparable loudness'
    approved_attention = {
        'chime-crystal-attention.wav': ('4c06e7881f627223fdc548f53839507064b604439cfadf50b6160176758919f7', 1.22),
        'chime-gravity-attention.wav': ('6f58e5231fc54ba773c86267165d989d7649961988ae7519006d540ad4252c9a', 1.35),
    }
    if path.name in approved_attention:
        sha, seconds = approved_attention[path.name]
        assert hashlib.sha256(path.read_bytes()).hexdigest() == sha, 'Must match the user-selected audition exactly'
        assert abs(len(data) / 44100 - seconds) < .001
    results.append({'file': path.name, 'seconds': len(data) / 44100,
                    'integratedLUFS': integrated, 'truePeakDBTP': float(loudness['input_tp']),
                    'energyAbove4kRelativeDB': high, 'sha256': hashlib.sha256(path.read_bytes()).hexdigest()})
print(json.dumps({'method': 'PCM checks and ffmpeg loudnorm input measurement; not a listening verdict',
                  'cues': results}, indent=2))
