import pathlib
import tempfile
import unittest
from unittest.mock import patch

from abi_audit import argument_evidence, summarize, audit, WRAPPERS


class ArgumentEvidenceTests(unittest.TestCase):
    def test_argument_forwarding_and_tail_entry(self):
        report = argument_evidence([('br', 'x0')])
        transfer = report['indirect_transfers'][0]
        self.assertEqual(transfer['target'], {'entry_argument': 0, 'bits': 64})
        self.assertEqual(transfer['integer_arguments'],
                         [{'entry_argument': i, 'bits': 64} for i in range(8)])
        self.assertTrue(transfer['tail_transfer'])
        self.assertFalse(report['complete_signature_recovered'])

    def test_aapcs_saved_registers_survive_calls(self):
        report = argument_evidence([
            ('stp', 'x19, x20, [sp, #-16]!'),
            ('mov', 'x19, x0'), ('mov', 'x20, x1'), ('mov', 'w0, w2'),
            ('bl', '_pthread_jit_write_protect_np'),
            ('mov', 'x0, x19'), ('mov', 'x1, x20'),
            ('ldp', 'x19, x20, [sp], #16'),
            ('b', '_sys_icache_invalidate')])
        self.assertEqual(report['api_calls'][0]['arguments'], [{'entry_argument': 2, 'bits': 32}])
        self.assertEqual(report['api_calls'][1]['arguments'],
                         [{'entry_argument': i, 'bits': 64} for i in (0, 1)])

    def test_call_clobbers_caller_saved_state(self):
        report = argument_evidence([('bl', '_unrelated_api'), ('b', '_munmap')])
        self.assertEqual(report['api_calls'][0]['arguments'], [{'unknown': True}] * 2)

    def test_unknown_operation_and_branch_stop_inference(self):
        for instruction in [('csel', 'x0, x1, x2, eq'), ('b.eq', '0x100'),
                            ('ldr', 'x0, [x1]'), ('movz', 'x0, #1, lsl #16')]:
            report = argument_evidence([instruction, ('b', '_munmap')])
            self.assertEqual(report['api_calls'], [])

    def test_constants_and_word_zero_extension(self):
        report = argument_evidence([('mov', 'w0, #-1'), ('mov', 'x1, #0'), ('b', '_munmap')])
        self.assertEqual(report['api_calls'][0]['arguments'],
                         [{'constant': 0xffffffff}, {'constant': 0}])

    def test_overlapping_stack_store_invalidates_wide_save(self):
        report = argument_evidence([('str', 'x0, [sp, #-8]'),
                                   ('str', 'w1, [sp, #-4]'),
                                   ('ldr', 'x0, [sp, #-8]'), ('b', '_munmap')])
        self.assertEqual(report['api_calls'][0]['arguments'][0], {'unknown': True})

    def test_stack_offsets_are_not_exposed(self):
        report = argument_evidence([('sub', 'sp, sp, #32'), ('mov', 'x0, sp'), ('b', '_munmap')])
        self.assertEqual(report['api_calls'][0]['arguments'][0], {'unknown': True})
        self.assertNotIn('32', str(report))

    def test_section_boundaries_and_call_kind(self):
        report = summarize('''(__TEXT,__text) section
_c_jit:
 1000: d61f0000 br x0
_private_caller:
 1004: 00 00 00 00 bl _c_jit
 1008: bl 0x1234 ; symbol stub for: _c_free_memory
(__DATA,__data) section
 2000: bl _c_get_memory
''')
        self.assertEqual(report['wrapper_evidence']['_c_jit']['prefix_stop'], 'indirect_transfer')
        self.assertNotIn('_private_caller', str(report))
        self.assertNotIn('1234', str(report))
        # Calls outside a labeled code function are not counted.
        self.assertEqual(report['named_wrapper_calls'], [
            {'wrapper': '_c_free_memory', 'kind': 'stub', 'count': 1},
            {'wrapper': '_c_jit', 'kind': 'in_image_named', 'count': 1}])

    def test_missing_wrappers_and_changed_input_fail(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            for name in ('Turing Complete', 'compile.dylib'):
                (root / name).write_bytes(b'fixture')
            with patch('abi_audit.subprocess.check_output', return_value=''):
                with self.assertRaisesRegex(ValueError, 'missing'): audit(root, 'tool')
            def changed(*_args, **_kwargs):
                (root / 'Turing Complete').write_bytes(b'changed')
                return '\n'.join(name + ':\n 1000: ret' for name in WRAPPERS)
            with patch('abi_audit.subprocess.check_output', side_effect=changed):
                with self.assertRaisesRegex(ValueError, 'changed'): audit(root, 'tool')

    def test_unresolved_named_target_is_not_in_image_proof(self):
        report = summarize('_fixture:\n 1000: bl _c_jit\n')
        self.assertEqual(report['named_wrapper_calls'][0]['kind'], 'named_unresolved')


if __name__ == '__main__': unittest.main()
