"""Remove generated local credentials before publishing test stack logs."""
import sys
from pathlib import Path

values = [line.partition("=")[2] for line in Path(".env.local").read_text().splitlines()
          if "=" in line and not line.startswith("#")]
for line in sys.stdin:
    for secret in sorted(values, key=len, reverse=True):
        if secret:
            line = line.replace(secret, "[redacted]")
    print(line, end="")
