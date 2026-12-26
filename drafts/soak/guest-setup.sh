#!/bin/bash
# images and the compose file. In the guest, as root.
set -e; mkdir -p /root/cl/job; cd /root/cl
cat >job/job.py <<'P'
import sys,time
from pyspark.sql import SparkSession, functions as F
s=SparkSession.builder.master("local[2]").config("spark.sql.shuffle.partitions","8").config("spark.driver.memory","2g").appName("job").getOrCreate()
for r in range(int(sys.argv[1])):
    a=s.range(320).withColumn("k",F.col("id")%17); b=s.range(320).withColumn("k",F.col("id")%17).withColumnRenamed("id","j")
    print(r,a.join(b,"k").groupBy("k").agg(F.sum("j"),F.count("*")).orderBy("k").collect()[:2],flush=True)
    a.write.mode("overwrite").parquet("/tmp/out"); s.read.parquet("/tmp/out").count(); time.sleep(0.3)
s.stop()
P
cat >srv.py <<'P'
import http.server,threading,urllib.request,time,os
threading.Thread(target=http.server.ThreadingHTTPServer(("",8000),http.server.SimpleHTTPRequestHandler).serve_forever,daemon=True).start()
while True:
    try: urllib.request.urlopen("http://%s:8000/"%os.environ["PEER"],timeout=2).read()
    except Exception: pass
    time.sleep(0.05)
P
cat >compose.yml <<'Y'
services:
  source-db: {image: "postgres:17", mem_limit: 1g, environment: {POSTGRES_PASSWORD: test}, volumes: ["src:/var/lib/postgresql/data"], healthcheck: {test: ["CMD-SHELL","pg_isready -U postgres"], interval: 1s, retries: 300}}
  config-db: {image: "ankane/pgvector:v0.5.1", mem_limit: 1g, environment: {POSTGRES_PASSWORD: test}, volumes: ["cfg:/var/lib/postgresql/data"], healthcheck: {test: ["CMD-SHELL","pg_isready -U postgres"], interval: 1s, retries: 300}}
  redis: {image: "redis:7-alpine", mem_limit: 256m, volumes: ["red:/data"]}
  receiver: {image: "python:3.12-alpine", mem_limit: 256m, init: true, environment: {PEER: model-sink}, volumes: ["./srv.py:/srv.py:ro"], command: ["python","/srv.py"]}
  model-sink: {image: "python:3.12-alpine", mem_limit: 256m, init: true, environment: {PEER: receiver}, volumes: ["./srv.py:/srv.py:ro"], command: ["python","/srv.py"]}
  worker: {image: "apache/spark:3.5.5-scala2.12-java17-python3-ubuntu", user: root, cpus: 2, mem_limit: 4g, memswap_limit: 4g, shm_size: 64m, depends_on: {source-db: {condition: service_healthy}, config-db: {condition: service_healthy}}, volumes: ["./job:/job:ro"], command: ["/opt/spark/bin/spark-submit","/job/job.py","${N:-5}"]}
volumes: {src: {}, cfg: {}, red: {}}
Y
docker images
# a place on the disk that the guest never uses: the host writes there to hold the lock of the file of the disk (trouble.py)
fallocate -l 1G /root/reserve; sync; b=$(stat -f -c %S /); filefrag -v /root/reserve | awk -v b=$b '/^ *[0-9]+:/{gsub(/[.:]/," "); s=$4; n=$6; if (s!=e) {o=s; l=0} l+=n; e=s+n; if (l>best) {best=l; at=o}} END{print at*b, best*b}' >/root/reserve.at; cat /root/reserve.at
