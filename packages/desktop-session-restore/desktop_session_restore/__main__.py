"""Allow `python3 -m desktop_session_restore` execution."""

import sys

from .cli import main

if __name__ == "__main__":
    sys.exit(main())
