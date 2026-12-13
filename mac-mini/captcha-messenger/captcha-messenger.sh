#!/usr/bin/env bash

# Exit immediately if a command exits with a non-zero status
set -e

# Resolve directory of this script
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"

# Path to the virtual environment activation script
VENV_PATH="${SCRIPT_DIR}/captcha-messenger-env/bin/activate"

# Verify virtual environment exists
if [ ! -f "$VENV_PATH" ]; then
    echo "Error: Virtual environment not found at ${VENV_PATH}" >&2
    exit 1
fi

# Activate virtual environment
source "$VENV_PATH"

# Run the Python script passing along any CLI arguments
python3 "${SCRIPT_DIR}/captcha-messenger.py" "$@"
