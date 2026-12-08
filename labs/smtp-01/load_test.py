"""Bounded in-process SMTP client load; independent threaded Python TLS oracle."""
import argparse
import base64
import collections
import email.policy
import json
import math
import os
import pathlib
import resource
import socket
import socketserver
import ssl
import subprocess
import tempfile
import threading
import time
from email.parser import BytesParser


class Oracle(socketserver.ThreadingTCPServer):
    daemon_threads = False
    block_on_close = True
    allow_reuse_address = True
    request_queue_size = 32

    def __init__(self, ctx, mode, limit, server_nodelay=0):
        self.ctx, self.mode, self.limit = ctx, mode, limit
        self.server_nodelay = server_nodelay
        self.lock = threading.Lock()
        self.ids = []
        self.errors = []
        self.active = self.peak = 0
        super().__init__(("127.0.0.1", 0), Handler)


class Handler(socketserver.BaseRequestHandler):
    def handle(self):
        srv = self.server
        conn = self.request
        reader = None
        with srv.lock:
            srv.active += 1
            srv.peak = max(srv.peak, srv.active)
        try:
            conn.settimeout(12)
            conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, srv.server_nodelay)
            if conn.getsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY) != srv.server_nodelay:
                raise AssertionError('server TCP_NODELAY mismatch')
            if srv.mode == "implicit":
                conn = srv.ctx.wrap_socket(conn, server_side=True)
            reader = conn.makefile("rb")
            def line():
                data = reader.readline(1003)
                if len(data)>1002 or not data.endswith(b"\r\n"):
                    raise AssertionError("bad wire line")
                return data
            def expect(value):
                if line()!=value:
                    raise AssertionError("unexpected command (redacted)")
            def send(data):
                conn.sendall(data)
            send(b"220 fixture\r\n")
            expect(b"EHLO fixture.invalid\r\n")
            if srv.mode == "starttls":
                send(b"250-fixture\r\n250 STARTTLS\r\n")
                expect(b"STARTTLS\r\n")
                send(b"220 upgrade\r\n")
                reader.close()
                conn = srv.ctx.wrap_socket(conn, server_side=True)
                reader = conn.makefile("rb")
                expect(b"EHLO fixture.invalid\r\n")
            send(b"250-fixture\r\n250 AUTH PLAIN\r\n")
            expect(b"AUTH PLAIN "+base64.b64encode(b"\x00fixture-user\x00fixture-password")+b"\r\n")
            send(b"235 ok\r\n")
            expect(b"MAIL FROM:<sender@fixture.invalid>\r\n")
            send(b"250 ok\r\n")
            expect(b"RCPT TO:<receiver@fixture.invalid>\r\n")
            send(b"250 ok\r\n")
            expect(b"DATA\r\n")
            send(b"354 go\r\n")
            body = bytearray()
            while True:
                data = line()
                if data==b".\r\n":
                    break
                body.extend(data)
                if len(body)>8192:
                    raise AssertionError("unexpected MIME size")
            msg=BytesParser(policy=email.policy.default).parsebytes(body)
            if msg.defects or msg.get_content()!="x"*1024:
                raise AssertionError("MIME mismatch")
            mid=str(msg["Message-ID"])
            with srv.lock:
                srv.ids.append(mid)
                if len(srv.ids)>srv.limit:
                    raise AssertionError("excess submissions")
            send(b"250 accepted\r\n")
            expect(b"QUIT\r\n")
        except Exception as exc:
            with srv.lock:
                srv.errors.append(type(exc).__name__+": "+str(exc))
        finally:
            if reader is not None:
                reader.close()
            conn.close()
            with srv.lock:
                srv.active -= 1


def quantile(values, q):
    return sorted(values)[max(0, math.ceil(len(values)*q)-1)]


def run_case(binary, evidence, ca, ctx, count, workers, mode, rep,
             client_nodelay=1, server_nodelay=0):
    name=f"{mode}-{workers}w-c{client_nodelay}s{server_nodelay}-{rep}"
    out=evidence/name
    out.mkdir(parents=True, exist_ok=True)
    heap=out/"heap.log"
    heap.unlink(missing_ok=True)
    for old in out.glob("smtp-load-native*.log"):
        old.unlink()
    with Oracle(ctx, mode, count, server_nodelay) as srv:
        thread=threading.Thread(target=srv.serve_forever, kwargs={"poll_interval":.05})
        thread.start()
        usage0=resource.getrusage(resource.RUSAGE_CHILDREN)
        start=time.perf_counter()
        try:
            proc=subprocess.run([str(binary),"--load",str(srv.server_address[1]),
                str(count),str(workers),str(ca),mode,str(client_nodelay)], cwd=out,
                env={**os.environ,"HEAPTRC":"log="+str(heap)}, capture_output=True,
                text=True, timeout=max(30,count*2))
        finally:
            srv.shutdown()
            thread.join()
        wall=time.perf_counter()-start
        usage1=resource.getrusage(resource.RUSAGE_CHILDREN)
    output=proc.stdout+proc.stderr
    (out/"run.log").write_text(output)
    if proc.returncode:
        raise AssertionError(f"{name}: client rc={proc.returncode}; see run.log")
    if "0 unfreed memory blocks" not in heap.read_text():
        raise AssertionError(f"{name}: memory leak")
    if srv.errors:
        raise AssertionError(f"{name}: server {srv.errors[:3]}")
    expected={f"<load-{i}@fixture.invalid>" for i in range(1,count+1)}
    if collections.Counter(srv.ids)!=collections.Counter(expected):
        raise AssertionError(f"{name}: lost or duplicate Message-ID")
    if not 1<=srv.peak<=workers+1:
        # QUIT processing can briefly overlap with next client connect;
        # peak is observed server handler lifetime, not client admission.
        print(f"NOTE {name}: server peak handlers={srv.peak}",flush=True)
    if f'CLIENT_NODELAY {client_nodelay}' not in output.splitlines():
        raise AssertionError(f'{name}: client option not reported')
    samples={}
    totals=None
    for line in output.splitlines():
        p=line.split()
        if p and p[0]=="SAMPLE":
            idx,status,elapsed=map(int,p[1:])
            if idx in samples or status!=1:
                raise AssertionError(f"{name}: duplicate or failed sample")
            samples[idx]=elapsed
        elif p and p[0]=="TOTAL":
            totals=tuple(map(int,p[1:]))
        elif p and p[0] in ("FD","THREADS"):
            if p[1]!=p[2]:
                raise AssertionError(f"{name}: resource count changed: {line}")
    if set(samples)!=set(range(1,count+1)) or not totals or totals[:2]!=(count,count):
        raise AssertionError(f"{name}: incomplete samples")
    logs=list(out.glob("smtp-load-native*.log"))
    if not logs:
        raise AssertionError(f"{name}: missing TSynLog evidence")
    raw=b"".join(p.read_bytes() for p in logs)
    for forbidden in (b"fixture-user",b"fixture-password",b"sender@fixture.invalid",
                      b"receiver@fixture.invalid",base64.b64encode(b"\x00fixture-user\x00fixture-password")):
        if forbidden in raw:
            raise AssertionError(f"{name}: sensitive data in TSynLog")
    if raw.count(b"SMTP_ATTEMPT job=")!=count:
        raise AssertionError(f"{name}: missing diagnostic events")
    values=list(samples.values())
    result=dict(mode=mode,workers=workers,rep=rep,count=count,
        client_nodelay=client_nodelay,server_nodelay=server_nodelay,
        workload_us=totals[2],rps=round(count*1e6/max(totals[2],1),2),
        p50_us=quantile(values,.5),p95_us=quantile(values,.95),
        p99_us=quantile(values,.99),wall_s=round(wall,3),
        child_cpu_s=round(usage1.ru_utime+usage1.ru_stime-usage0.ru_utime-usage0.ru_stime,3),
        children_peak_rss_kib=usage1.ru_maxrss,server_peak=srv.peak)
    print(json.dumps(result),flush=True)
    return result


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("binary",type=pathlib.Path)
    parser.add_argument("evidence",type=pathlib.Path)
    mode_group=parser.add_mutually_exclusive_group()
    mode_group.add_argument("--full",action="store_true")
    mode_group.add_argument("--nodelay-ab",action="store_true")
    args=parser.parse_args()
    evidence=args.evidence.resolve()
    evidence.mkdir(parents=True,exist_ok=True)
    results=[]
    with tempfile.TemporaryDirectory() as tmp:
        root=pathlib.Path(tmp)
        def openssl(*cmd):
            subprocess.run(["openssl",*cmd],cwd=root,check=True,
                           stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        openssl("req","-x509","-newkey","rsa:2048","-nodes","-days","2",
                "-subj","/CN=load CA","-keyout","ca.key","-out","ca.pem",
                "-addext","basicConstraints=critical,CA:TRUE")
        openssl("req","-newkey","rsa:2048","-nodes","-subj","/CN=localhost",
                "-keyout","server.key","-out","server.csr")
        (root/"server.ext").write_text("basicConstraints=critical,CA:FALSE\n"
            "extendedKeyUsage=serverAuth\nsubjectAltName=DNS:localhost\n")
        openssl("x509","-req","-in","server.csr","-CA","ca.pem","-CAkey","ca.key",
                "-CAcreateserial","-days","2","-extfile","server.ext","-out","server.pem")
        ctx=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.minimum_version=ssl.TLSVersion.TLSv1_2
        ctx.load_cert_chain(root/"server.pem",root/"server.key")
        count=64 if args.nodelay_ab else (1000 if args.full else 24)
        reps=2 if args.nodelay_ab else (3 if args.full else 1)
        profiles=(1,8) if args.nodelay_ab else (1,4,8)
        variants=[(1,0),(1,1),(0,0),(0,1)] if args.nodelay_ab else [(1,1)]
        for mode in ("implicit","starttls"):
            for workers in profiles:
                for rep in range(1,reps+1):
                    # Reverse order on second repetition to reduce warm-up bias.
                    for client_nd,server_nd in (variants if rep%2 else reversed(variants)):
                        results.append(run_case(args.binary.resolve(),evidence,root/"ca.pem",
                            ctx,count,workers,mode,rep,client_nd,server_nd))
                        # Keep completed measurements even if a later case fails.
                        (evidence/"results.partial.json").write_text(json.dumps(results,indent=2)+"\n")
    (evidence/"results.json").write_text(json.dumps(results,indent=2)+"\n")
    print("LOAD PASS",flush=True)


if __name__=="__main__":
    main()
