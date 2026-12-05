"""Portable service entry point; authentication is mandatory in the API."""
from pathlib import Path
import os
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent / 'api'))
from api.app import app

if __name__ == '__main__':
    app.run(host=os.getenv('API_HOST', '127.0.0.1'), port=int(os.getenv('API_PORT', '5051')), debug=False)
