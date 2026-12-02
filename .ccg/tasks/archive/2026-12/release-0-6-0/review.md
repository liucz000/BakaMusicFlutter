Local review: approved. Only the application version changes from 0.5.8+5008 to 0.6.0+6000; no 0.5.9 release is created. The existing main/pubspec push trigger builds both mobile platforms and owns release tagging/publication. External Claude review was skipped per the machine-wide user instruction.

Validation: python -m unittest discover -s scripts -p test_mobile_ci.py (31 passed); python scripts/ci_mobile.py version (build=true, version=0.6.0+6000); git diff --check (passed). CI build and device verification are separate from these host checks.
