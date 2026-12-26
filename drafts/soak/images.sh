#!/bin/bash
# images.sh: the images of the pattern, pulled by the Docker of the host, into images.tar
cd "$(dirname "$0")" || exit 1; I="postgres:17 redis:7-alpine python:3.12-alpine ankane/pgvector:v0.5.1 apache/spark:3.5.5-scala2.12-java17-python3-ubuntu"
for i in $I; do for t in 1 2 3; do docker pull -q $i && break; sleep 3; done || exit 1; done; docker save -o images.tar $I && ls -la images.tar && echo IMAGES-OK
