"""DocuAI converter server: PDF -> editable Word (.docx), free and open source.

* Digital PDFs (with a text layer): pdf2docx rebuilds paragraphs, fonts,
  tables and pictures as real Word content.
* Scanned pages (no text layer): PaddleOCR PP-StructureV3 (small Apache-2.0
  models: layout, OCR, tables) and its built-in Word export.

POST /convert/pdf-to-docx   multipart field "file" (a PDF)
     optional header X-API-Key when API_KEY is set
-> application/vnd.openxmlformats-officedocument.wordprocessingml.document
GET  /health                -> {"ok": true, "ocr": <PP-StructureV3 loaded>}
"""
import os
import shutil
import tempfile
import threading
from pathlib import Path

import pymupdf
from fastapi import FastAPI, File, Header, HTTPException, UploadFile
from fastapi.responses import FileResponse, JSONResponse
from starlette.background import BackgroundTask

API_KEY = os.environ.get("API_KEY", "")
MAX_MB = int(os.environ.get("MAX_MB", "40"))
MAX_PAGES = int(os.environ.get("MAX_PAGES", "200"))
OCR_LANG = os.environ.get("OCR_LANG", "en")
ENABLE_OCR = os.environ.get("ENABLE_OCR", "1") == "1"
DOCX_MIME = "application/vnd.openxmlformats-officedocument.wordprocessingml.document"

app = FastAPI(title="DocuAI converter")
_ocr = None
_ocr_lock = threading.Lock()   # PP-StructureV3 is not thread safe
_job_lock = threading.Semaphore(int(os.environ.get("WORKERS", "2")))


def ocr_pipeline():
    """Loads PP-StructureV3 once, with light models for CPU."""
    global _ocr
    if _ocr is None:
        from paddleocr import PPStructureV3
        _ocr = PPStructureV3(
            lang=OCR_LANG,
            use_doc_orientation_classify=False,
            use_doc_unwarping=False,
            use_textline_orientation=False,
            use_seal_recognition=False,
            use_chart_recognition=False,
            use_formula_recognition=False,
            text_detection_model_name="PP-OCRv5_mobile_det",
            text_recognition_model_name="en_PP-OCRv5_mobile_rec" if OCR_LANG == "en" else "PP-OCRv5_mobile_rec",
            device="cpu",
            # ONNX Runtime: small, fast on CPU, works on x86 and ARM
            # (Oracle Ampere); the Paddle runtime crashes on some ARM hosts.
            engine=os.environ.get("OCR_ENGINE", "onnxruntime"),
        )
    return _ocr


def is_scanned(page: "pymupdf.Page") -> bool:
    """A page is scanned when it has almost no real text but carries images."""
    text = page.get_text("text").strip()
    if len(text) >= 25:
        return False
    return bool(page.get_images(full=False)) or len(text) == 0


def digital_to_docx(pdf: Path, out: Path, pages=None):
    from pdf2docx import Converter
    cv = Converter(str(pdf))
    try:
        cv.convert(str(out), pages=pages, multi_processing=False)
    finally:
        cv.close()


def scanned_to_docx(pdf: Path, out: Path, page_indexes, work: Path):
    """Each scanned page -> PP-StructureV3 -> page .docx; returns the files."""
    doc = pymupdf.open(pdf)
    files = []
    with _ocr_lock:
        pipe = ocr_pipeline()
        for i in page_indexes:
            png = work / f"page_{i:04d}.png"
            doc[i].get_pixmap(dpi=int(os.environ.get("OCR_DPI", "150"))).save(png)
            res_dir = work / f"res_{i:04d}"
            res_dir.mkdir()
            for res in pipe.predict(str(png)):
                res.save_to_word(save_path=str(res_dir))
            files += sorted(res_dir.glob("*.docx"))
    doc.close()
    return files


def merge(parts, out: Path):
    from docx import Document
    from docx.enum.section import WD_SECTION
    from docxcompose.composer import Composer
    master = Document(str(parts[0]))
    comp = Composer(master)
    for p in parts[1:]:
        master.add_section(WD_SECTION.NEW_PAGE)
        comp.append(Document(str(p)))
    comp.save(str(out))


def convert(pdf: Path, out: Path, work: Path) -> dict:
    doc = pymupdf.open(pdf)
    n = doc.page_count
    if n == 0:
        raise HTTPException(422, "This PDF has no pages")
    if n > MAX_PAGES:
        raise HTTPException(413, f"PDF has {n} pages; the limit is {MAX_PAGES}")
    scanned = [i for i in range(n) if is_scanned(doc[i])] if ENABLE_OCR else []
    doc.close()

    if not scanned:
        digital_to_docx(pdf, out)
        return {"pages": n, "ocr_pages": 0}
    if len(scanned) == n:
        parts = scanned_to_docx(pdf, out, scanned, work)
        merge(parts, out) if len(parts) > 1 else shutil.copy(parts[0], out)
        return {"pages": n, "ocr_pages": n}

    # Mixed: keep page order, group runs of digital pages for pdf2docx.
    parts, run = [], []
    def flush():
        if run:
            f = work / f"digital_{run[0]:04d}.docx"
            digital_to_docx(pdf, f, pages=list(run))
            parts.append(f)
            run.clear()
    for i in range(n):
        if i in scanned:
            flush()
            parts += scanned_to_docx(pdf, out, [i], work)
        else:
            run.append(i)
    flush()
    merge(parts, out)
    return {"pages": n, "ocr_pages": len(scanned)}


@app.get("/health")
def health():
    return {"ok": True, "ocr": _ocr is not None, "ocr_enabled": ENABLE_OCR}


@app.post("/convert/pdf-to-docx")
def pdf_to_docx(file: UploadFile = File(...), x_api_key: str = Header(default="")):
    if API_KEY and x_api_key != API_KEY:
        raise HTTPException(401, "Bad API key")
    work = Path(tempfile.mkdtemp(prefix="docuai_"))
    try:
        pdf = work / "in.pdf"
        size = 0
        with pdf.open("wb") as f:
            while chunk := file.file.read(1 << 20):
                size += len(chunk)
                if size > MAX_MB << 20:
                    raise HTTPException(413, f"File is over {MAX_MB} MB")
                f.write(chunk)
        try:
            pymupdf.open(pdf).close()
        except Exception:
            raise HTTPException(422, "Not a readable PDF")
        out = work / "out.docx"
        with _job_lock:
            info = convert(pdf, out, work)
        name = Path(file.filename or "document.pdf").stem + ".docx"
        return FileResponse(
            out, media_type=DOCX_MIME, filename=name,
            headers={"X-Pages": str(info["pages"]), "X-Ocr-Pages": str(info["ocr_pages"])},
            background=BackgroundTask(shutil.rmtree, work, True),
        )
    except HTTPException:
        shutil.rmtree(work, True)
        raise
    except Exception as e:
        shutil.rmtree(work, True)
        return JSONResponse({"detail": f"Conversion failed: {e}"}, status_code=500)


if os.environ.get("PRELOAD_OCR", "1") == "1" and ENABLE_OCR:
    threading.Thread(target=lambda: ocr_pipeline(), daemon=True).start()
