#!/usr/bin/env python3
"""Explicit model installation; no weights or authentication are bundled."""
import argparse,os
from pathlib import Path

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--model',choices=['large-v3','turbo'],default='large-v3')
    args=parser.parse_args()
    from huggingface_hub import snapshot_download
    names={'large-v3':'Systran/faster-whisper-large-v3','turbo':'mobiuslabsgmbh/faster-whisper-large-v3-turbo'}
    directory=Path(os.environ.get('LOI_MODEL_ROOT',str(Path.home()/'.cache/loi/models')))/('faster-whisper-large-v3' if args.model=='large-v3' else 'faster-whisper-large-v3-turbo')
    snapshot_download(names[args.model],local_dir=directory)
    print('Model installation complete.')

if __name__=='__main__':main()
