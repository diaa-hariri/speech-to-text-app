# Silero VAD model

Place `silero_vad.onnx` in this directory. The Flutter app loads it at startup
via `rootBundle.load('assets/models/silero_vad.onnx')`.

## Download

Official Silero VAD v5 ONNX model (~1.8 MB):

  https://github.com/snakers4/silero-vad/raw/master/src/silero_vad/data/silero_vad.onnx

Download with curl:

```bash
curl -L -o silero_vad.onnx \
  https://github.com/snakers4/silero-vad/raw/master/src/silero_vad/data/silero_vad.onnx
```

Or PowerShell:

```powershell
Invoke-WebRequest `
  -Uri "https://github.com/snakers4/silero-vad/raw/master/src/silero_vad/data/silero_vad.onnx" `
  -OutFile "silero_vad.onnx"
```

## License

Silero VAD is MIT-licensed. See https://github.com/snakers4/silero-vad.

## Notes

- The app fails open: if the model isn't bundled or fails to load, audio
  uploads proceed without VAD trimming.
- Model is loaded once per app launch and reused.
