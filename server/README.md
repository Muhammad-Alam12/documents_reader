# DocuAI converter server (free, open source)

Better PDF -> Word than the phone can do on its own. No paid API.

| Page type | Engine | License |
|---|---|---|
| Digital PDF (has text) | [pdf2docx](https://github.com/ArtifexSoftware/pdf2docx): real paragraphs, fonts, tables, images | GPL-3.0 |
| Scanned page (image only) | [PaddleOCR PP-StructureV3](https://github.com/PaddlePaddle/PaddleOCR): small layout + OCR + table models, built-in Word export | Apache-2.0 |

The app (`lib/app/services/convert/remote_pdf_word.dart`) sends the PDF here
first and falls back to the on-device converter when the server is not set,
offline, or fails.

## API
- `POST /convert/pdf-to-docx` — multipart field `file`; header `X-API-Key` if `API_KEY` is set. Returns the `.docx` (headers `X-Pages`, `X-Ocr-Pages`).
- `GET /health`

## Run locally
```bash
cd server
pip install -r requirements.txt
uvicorn app:app --host 0.0.0.0 --port 8000
curl -F file=@my.pdf http://localhost:8000/convert/pdf-to-docx -o my.docx
```

## Deploy free (Docker)
Needs about 2.5 GB RAM for OCR (measured) (Render's free 512 MB is too small; set `ENABLE_OCR=0`
there to run pdf2docx only). Free options with enough RAM:
- **Oracle Cloud Always Free** VM, or any VPS / your own PC with Docker:
```bash
docker build -t docuai-converter server
docker run -d --restart=always -p 8000:8000 -e API_KEY=change-me docuai-converter
```
Put it behind HTTPS (Caddy / Cloudflare Tunnel) for release builds.

## Env vars
`API_KEY` (optional), `ENABLE_OCR` (1/0), `OCR_LANG` (en), `MAX_MB` (40),
`MAX_PAGES` (200), `WORKERS` (2), `PRELOAD_OCR` (1), `OCR_DPI` (150), `OCR_ENGINE` (onnxruntime).

## App config
In `config/dart_defines.json`:
```json
"CONVERTER_URL": "https://your-server.example.com",
"CONVERTER_API_KEY": "change-me"
```
