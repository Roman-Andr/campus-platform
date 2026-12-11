FROM docker.io/library/python:3.14.10-slim-trixie

RUN apt-get update \
    && apt-get install -y --no-install-recommends age postgresql-client \
    && rm -rf /var/lib/apt/lists/* \
    && pip install --no-cache-dir boto3==1.44.3

WORKDIR /opt/campus-files
COPY campus-files.py references.sql ./
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
USER 10001:10001
ENTRYPOINT ["python", "/opt/campus-files/campus-files.py"]
