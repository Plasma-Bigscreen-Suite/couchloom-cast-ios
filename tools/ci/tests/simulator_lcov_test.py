#!/usr/bin/env python3
"""Checks what tools/ci/simulator_lcov.py keeps of llvm-cov's output."""

import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
from simulator_lcov import keep  # noqa: E402


def lcov(path: str, *lines: str) -> str:
    return "\n".join([f"SF:{path}", *lines, "end_of_record"]) + "\n"


class Keep(unittest.TestCase):
    def test_only_the_sources_with_their_path_in_the_repository(self) -> None:
        text = lcov("/repo/Sources/A.swift", "DA:1,2") + lcov("/repo/Tests/B.swift", "DA:1,2")
        self.assertEqual(keep(text, "/repo"), lcov("Sources/A.swift", "DA:1,2"))

    def test_a_count_below_zero_is_no_proof_that_the_line_ran(self) -> None:
        text = lcov("/repo/App/A.swift", "DA:1,2", f"DA:2,{2**64 - 7}", "DA:3,0", f"FNDA:{2**64 - 1},f")
        self.assertEqual(keep(text, "/repo"), lcov("App/A.swift", "DA:1,2", "DA:2,0", "DA:3,0", "FNDA:0,f"))

    def test_a_large_count_stays(self) -> None:
        text = lcov("/repo/App/A.swift", f"DA:1,{2**62}")
        self.assertEqual(keep(text, "/repo"), text.replace("/repo/", ""))


if __name__ == "__main__":
    unittest.main()
