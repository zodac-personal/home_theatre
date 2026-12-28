# Makes the PDF recipe book from Tandoor's recipes. Built and run by scripts/backup/exports/tandoor.sh, not by a compose
# file: it takes the recipes as a tar on stdin and writes the PDF to stdout, so it needs no network, volumes or root.
FROM python:3.14.11-alpine3.25

RUN apk add --no-cache font-dejavu font-noto-emoji pango \
  && pip install --no-cache-dir weasyprint==70.0  # https://github.com/Kozea/WeasyPrint/releases

COPY recipe_book.py /recipe_book.py

USER 65534:65534
ENTRYPOINT ["python", "/recipe_book.py"]
