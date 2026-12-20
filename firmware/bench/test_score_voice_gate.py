import unittest
from score_voice_gate import COLUMNS, load_trials, locked_pass, metrics

def run(rows):
    return load_trials([','.join(COLUMNS), *rows])

def locked(n=30, delay=1000):
    return [f'locked,{i},10000000,{10000000+delay},ok' for i in range(n)]

class VoiceGate(unittest.TestCase):
    def test_valid_locked(self):
        self.assertTrue(locked_pass(run(locked())))
    def test_4_sec_strict_boundary(self):
        self.assertFalse(locked_pass(run(locked(delay=4_000_000))))
        self.assertTrue(locked_pass(run(locked(delay=3_999_999))))
    def test_foreground_does_not_top_up_locked(self):
        self.assertFalse(locked_pass(run(locked(29) + ['foreground,0,10,11,ok'])))
    def test_missing_audio_is_not_dropped(self):
        g = run(locked() + ['locked,miss,10,,no_audio'])
        self.assertEqual(metrics(g['locked']), (31, 1, 1000, 1000))
        self.assertFalse(locked_pass(g))
    def test_percentile_ranks_include_failures(self):
        self.assertEqual(metrics([1000]*9+[None]), (10,1,1000,None))
    def test_duplicate(self):
        with self.assertRaisesRegex(ValueError, 'duplicate'):
            run(locked() + ['locked,0,10,11,ok'])
    def test_malformed_rows(self):
        for line in ['locked,1,0,,ok', 'locked,1,2,1,ok',
                     'locked,1,-1,99,ok', 'locked,1,3,99,maybe', '',
                     'locked,1,0,18446744073709551616,ok']:
            with self.subTest(line=line), self.assertRaises(ValueError):
                run([line])

if __name__ == '__main__':
    unittest.main()
