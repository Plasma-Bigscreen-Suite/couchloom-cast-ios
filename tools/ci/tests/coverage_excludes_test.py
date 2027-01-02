#!/usr/bin/env python3
"""Checks what tools/ci/coverage_excludes.py makes of a coverage file."""

import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
from coverage_excludes import drop  # noqa: E402


def lcov(path: str, *lines: str) -> str:
    return "\n".join([f"SF:{path}", *lines, "end_of_record"]) + "\n"


class Drop(unittest.TestCase):
    def test_only_the_named_files_go(self) -> None:
        kept = lcov("App/A.swift", "DA:1,2")
        self.assertEqual(drop(kept + lcov("App/B.swift", "DA:1,0") + kept, ["App/B.swift"]), kept + kept)

    def test_a_count_below_zero_is_no_proof_that_the_line_ran(self) -> None:
        text = lcov("App/A.swift", "DA:1,2", f"DA:2,{2**64 - 7}", "DA:3,0", f"FNDA:{2**64 - 1},f")
        self.assertEqual(drop(text, []), lcov("App/A.swift", "DA:1,2", "DA:2,0", "DA:3,0", "FNDA:0,f"))

    def test_a_large_count_stays(self) -> None:
        text = lcov("App/A.swift", f"DA:1,{2**62}")
        self.assertEqual(drop(text, []), text)


if __name__ == "__main__":
    unittest.main()
