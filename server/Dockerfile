FROM python:3.11-slim
RUN apt-get update && apt-get install -y --no-install-recommends libgl1 libglib2.0-0 libgomp1 \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app.py .
ENV PORT=8000 WORKERS=1 MAX_MB=40 MAX_PAGES=200 OCR_LANG=en
# Downloads the small PP-StructureV3 models into the image so the first request is fast.
RUN python -c "import app; app.ocr_pipeline()" || true
EXPOSE 8000
CMD uvicorn app:app --host 0.0.0.0 --port ${PORT}
