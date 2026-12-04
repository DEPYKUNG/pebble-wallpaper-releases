"""Run standalone regression scripts. package.py runs the full AppKit self-check."""

from pathlib import Path
import subprocess
import sys


def main():
    directory = Path(__file__).resolve().parent
    for check in sorted(directory.glob('test_*.py')):
        print(f'=== {check.name} ===', flush=True)
        subprocess.run([sys.executable, str(check)], check=True)


if __name__ == '__main__':
    main()
