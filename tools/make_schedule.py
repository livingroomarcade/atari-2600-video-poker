# Video Poker for the Atari 2600, by Living Room Arcade. Dedicated to the public domain (CC0 1.0).
#
# make_schedule.py: runs both kernel schedulers and writes ../schedule.json, which emit.py reads.
# It takes a few minutes (the face-down search is the slow part). schedule.json is included in the
# package, so you only need to run this if you change a scheduler.
import json, os, sys, time
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import sched_up, sched_down

t = time.time()
U = {n: sched_up.build(n) for n in range(31)}            # face-up patterns 0-30 (31: normal.inc)
for n in range(1, 31):
    assert U[n]['A'] and U[n]['B'], n
print('face-up kernels: %.0f s' % (time.time() - t), flush=True)
D = {n: sched_down.build(n) for n in range(32)}          # face-down patterns 0-31
for n in D:
    assert all(D[n][k] for k in ('L1', 'L2', 'L3', 'L4')), n
print('face-down kernels: %.0f s' % (time.time() - t))
out = os.path.join(HERE, '..', 'schedule.json')
json.dump({'up': U, 'down': D}, open(out, 'w'), indent=None, separators=(',', ':'))
print('wrote', os.path.normpath(out))
