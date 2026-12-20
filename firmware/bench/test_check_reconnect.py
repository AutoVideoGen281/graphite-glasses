import csv, unittest
from check_reconnect import classify, FIELDS

def trace():
    streams = {
        'app': [(1,'write_pending',7),(1,'ack_timeout',7),(1,'app_disconnected',0),(2,'manual_reconnect',0),(2,'subscribed',0),(2,'fresh_write',8)],
        'board':[(4,'old_link_up',0),(4,'old_turn',7),(4,'gap_disconnected',0),(5,'new_link_up',0),(5,'fresh_release',8),(5,'fresh_audio_begin',8),(5,'fresh_audio_end',8)],
        'observer':[(0,'quiet_window',0),(0,'fresh_press_release',8),(0,'one_audible_reply',8)],
    }
    return [dict(zip(FIELDS, map(str,('T01',s,i+1,'B1' if s=='board' else '',epoch,event,turn))))
            for s, seq in streams.items() for i,(epoch,event,turn) in enumerate(seq)]

class Test(unittest.TestCase):
    def outcome(self, rows, want): self.assertEqual(classify(rows)['outcome'],want)
    def remove(self,e):
        r=trace(); victim=next(x for x in r if x['event']==e)
        return [dict(x,seq=str(int(x['seq'])-1)) if x['source']==victim['source'] and int(x['seq'])>int(victim['seq']) else x for x in r if x is not victim]
    def flag(self, r, source, e):
        return r+[dict(zip(FIELDS,('T01',source,str(sum(x['source']==source for x in r)+1),'B1' if source=='board' else '', '0',e,'0')))]
    def test_good(self): self.outcome(trace(),'PASS')
    def test_independent_stream_order(self): self.outcome(trace()[::-1],'PASS')
    def test_missing_physical_disconnect(self): self.outcome(self.remove('gap_disconnected'),'INCONCLUSIVE')
    def test_confirmed_same_link_fails(self):
        self.outcome(self.flag(self.remove('gap_disconnected'),'board','same_link_confirmed'),'FAIL')
    def test_app_only(self): self.outcome([x for x in trace() if x['source']=='app'],'INCONCLUSIVE')
    def test_reboot(self): self.outcome(self.flag(trace(),'board','board_reboot'),'INCONCLUSIVE')
    def test_stale_audio(self): self.outcome(self.flag(trace(),'observer','stale_audible_reply'),'FAIL')
    def test_no_sound(self): self.outcome(self.flag(self.remove('one_audible_reply'),'observer','no_fresh_audio'),'FAIL')
    def test_replayed_write(self): self.outcome(self.flag(trace(),'app','replayed_write'),'FAIL')
    def test_duplicate(self): self.outcome(trace()+[trace()[0]],'INVALID')
    def test_gap_in_log(self): self.outcome([r for r in trace() if r['event']!='old_turn'],'INVALID')
    def test_turn_mismatch(self):
        r=trace(); next(x for x in r if x['event']=='ack_timeout')['turn']='9'; self.outcome(r,'INVALID')
    def test_reconnect_too_soon(self):
        r=trace(); e,d=(next(x for x in r if x['event']==i) for i in ('manual_reconnect','app_disconnected')); e['seq'],d['seq']=d['seq'],e['seq']; self.outcome(r,'FAIL')
    def test_reused_wire_id_is_ambiguous_for_evidence(self):
        r=trace()
        for x in r:
            if x['turn']=='8': x['turn']='7'
        self.outcome(r,'INCONCLUSIVE')
    def test_phone_fresh_write_mismatch(self):
        r=trace(); next(x for x in r if x['event']=='fresh_write')['turn']='9'; self.outcome(r,'FAIL')
    def test_reboot_marker_change(self):
        r=trace()
        for x in r:
            if x['source']=='board' and x['epoch']=='5': x['boot']='B2'
        self.outcome(r,'INCONCLUSIVE')
    def test_reused_physical_epoch(self):
        r=trace()
        for x in r:
            if x['source']=='board' and x['epoch']=='5': x['epoch']='4'
        self.outcome(r,'FAIL')

if __name__=='__main__': unittest.main()
