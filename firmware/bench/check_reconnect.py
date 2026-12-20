import csv, json, sys
from pathlib import Path

FIELDS = ['trial','source','seq','boot','epoch','event','turn']
APP = ('write_pending','ack_timeout','app_disconnected','manual_reconnect','subscribed','fresh_write')
BOARD = ('old_link_up','old_turn','gap_disconnected','new_link_up','fresh_release','fresh_audio_begin','fresh_audio_end')
OBSERVER = ('quiet_window','fresh_press_release','one_audible_reply')
FLAGS = {'app': {'replayed_write'}, 'board': {'old_audio_resumed','board_reboot','same_link_confirmed'}, 'observer': {'extra_audible_reply','stale_audible_reply','no_fresh_audio'}}
REQUIRED = {'app':APP,'board':BOARD,'observer':OBSERVER}

def classify(rows):
    def result(outcome, reason): return {'outcome':outcome,'reason':reason}
    if not rows: return result('INVALID','no evidence rows')
    if len({r.get('trial') for r in rows}) != 1 or not rows[0].get('trial'):
        return result('INVALID','one nonempty, preassigned trial ID required')
    sequences = {k:[] for k in REQUIRED}
    board_boots = set()
    for r in rows:
        if set(r) != set(FIELDS) or any(not isinstance(r[k],str) for k in FIELDS):
            return result('INVALID','bad row shape')
        k,e = r['source'],r['event']
        if k not in REQUIRED or e not in REQUIRED[k]+tuple(FLAGS[k]):
            return result('INVALID','unknown source or event')
        try:
            seq, epoch, turn = [int(r[x]) if r[x] else 0 for x in ('seq','epoch','turn')]
        except ValueError:
            return result('INVALID','noninteger identity')
        if seq < 1 or epoch < 0 or not 0 <= turn <= 0xffffffff:
            return result('INVALID','invalid sequence, epoch or turn')
        if k == 'board':
            if not r['boot'].strip(): return result('INVALID','wearable rows require a boot marker')
            board_boots.add(r['boot'])
        sequences[k].append((seq,e,epoch,turn))
    events = {}
    for k, seq in sequences.items():
        seq.sort()
        if [x[0] for x in seq] != list(range(1,len(seq)+1)):
            return result('INVALID',f'{k}: duplicate or missing sequence')
        if len({x[1] for x in seq}) != len(seq):
            return result('INVALID',f'{k}: duplicate event')
        events[k] = {x[1]:(x[2],x[3]) for x in seq}
        order = [REQUIRED[k].index(x[1]) for x in seq if x[1] in REQUIRED[k]]
        if order != sorted(order):
            return result('FAIL',f'{k}: recovery events out of order')
    for k in REQUIRED:
        failures = FLAGS[k].intersection(events[k])-{'board_reboot'}
        if failures: return result('FAIL',f'{k}: {", ".join(sorted(failures))}')
    if 'board_reboot' in events['board'] or len(board_boots)>1:
        return result('INCONCLUSIVE','reboot recovery is a separate control, not a same-boot GAP proof')
    for k in REQUIRED:
        absent = set(REQUIRED[k])-events[k].keys()
        if absent: return result('INCONCLUSIVE',f'{k}: missing {", ".join(sorted(absent))}')
    a,b,o = (events[k] for k in ('app','board','observer'))
    old_app,new_app = a['write_pending'][0],a['manual_reconnect'][0]
    old_board,new_board = b['old_link_up'][0],b['new_link_up'][0]
    old_turn = b['old_turn'][1]
    new_turn = b['fresh_release'][1]
    if not (0 < old_app < new_app and 0 < old_board < new_board):
        return result('FAIL','expected two different, increasing local connection epochs')
    if any(a[e][0] != old_app for e in APP[:3]) or any(a[e][0] != new_app for e in APP[3:]):
        return result('FAIL','phone events attached to the wrong local connection')
    if any(b[e][0] != old_board for e in BOARD[:3]) or any(b[e][0] != new_board for e in BOARD[3:]):
        return result('FAIL','wearable events attached to the wrong physical connection')
    if old_turn == 0 or new_turn == 0 or any(a[e][1] != old_turn for e in APP[:2]):
        return result('INVALID','fault must be tied to the same observed, nonzero turn')
    if old_turn == new_turn:
        return result('INCONCLUSIVE','same wire ID cannot correlate the two attempts unambiguously; repeat with distinct IDs')
    if (any(b[e][1] != new_turn for e in BOARD[-2:]) or a['fresh_write'][1] != new_turn
            or o['one_audible_reply'][1] != new_turn or o['fresh_press_release'][1] != new_turn):
        return result('FAIL','fresh release, playback and acoustic annotation disagree')
    return result('PASS','app detached; wearable logged a new physical connection; only the fresh turn produced a reply under this observed trial')

def main():
    if len(sys.argv)!=2: raise SystemExit('usage: python3 check_reconnect.py TRACE.csv')
    try:
        with Path(sys.argv[1]).open(newline='', encoding='utf-8-sig') as f:
            reader=csv.DictReader(f,strict=True)
            if reader.fieldnames!=FIELDS: raise ValueError('header must be '+','.join(FIELDS))
            ans=classify(list(reader))
    except (OSError, ValueError, csv.Error) as e:
        ans={'outcome':'INVALID','reason':str(e)}
    print(json.dumps(ans))
    return 0 if ans['outcome']=='PASS' else 1

if __name__=='__main__': raise SystemExit(main())
