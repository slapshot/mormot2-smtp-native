#!/usr/bin/env python3
"""Independent loopback TLS relay; no real messages or credentials."""
import base64
import email.policy
from email.parser import BytesParser
import os
from pathlib import Path
import socket
import ssl
import subprocess
import sys
import tempfile
import threading

BIN, E = map(lambda x: Path(x).resolve(), sys.argv[1:3])

def require(ok, msg):
    if not ok:
        raise AssertionError(msg)

def exercise(ctx, cert, mode, action, uncertain=False):
    name = mode + '-' + action + ('-uncertain' if uncertain else '')
    errors, messages = [], []
    with socket.socket() as listener:
        listener.bind(('127.0.0.1', 0))
        listener.listen(1)
        listener.settimeout(4)
        port = listener.getsockname()[1]
        def serve():
            conn = None
            try:
                conn, _ = listener.accept()
                conn.settimeout(4)
                def send(data):
                    conn.sendall(data)
                def line():
                    data = bytearray()
                    while not data.endswith(b'\r\n'):
                        chunk = conn.recv(1)
                        if not chunk:
                            raise EOFError('unexpected EOF')
                        data.extend(chunk)
                        require(len(data) <= 4096, 'overlong line')
                    return bytes(data)
                def expect(data):
                    require(line() == data, 'unexpected command')
                def ehlo():
                    expect(b'EHLO fixture.invalid\r\n')
                if mode == 'implicit':
                    conn = ctx.wrap_socket(conn, server_side=True)
                send(b'220 fixture\r\n')
                ehlo()
                if mode == 'starttls':
                    send(b'250-fixture\r\n250 STARTTLS\r\n')
                    expect(b'STARTTLS\r\n')
                    send(b'220 ready\r\n')
                    conn = ctx.wrap_socket(conn, server_side=True)
                    ehlo()
                send(b'250-fixture\r\n250 AUTH PLAIN\r\n')
                if action == 'probe':
                    expect(b'QUIT\r\n')
                    return
                expect(b'AUTH PLAIN '+base64.b64encode(b'\0fixture-user\0fixture-password')+b'\r\n')
                send(b'235 authenticated\r\n')
                expect(b'MAIL FROM:<sender@fixture.invalid>\r\n')
                send(b'250 ok\r\n')
                expect(b'RCPT TO:<receiver@fixture.invalid>\r\n')
                send(b'250 ok\r\n')
                expect(b'DATA\r\n')
                send(b'354 go\r\n')
                data = bytearray()
                while True:
                    row = line()
                    if row == b'.\r\n':
                        break
                    data.extend(row[1:] if row.startswith(b'..') else row)
                    require(len(data) <= 32768, 'unexpected message size')
                messages.append(bytes(data))
                if not uncertain:
                    send(b'250 accepted\r\n')
                    expect(b'QUIT\r\n')
            except Exception as exc:
                errors.append(type(exc).__name__ + ': ' + str(exc))
            finally:
                if conn is not None:
                    conn.close()
        thread = threading.Thread(target=serve)
        if action != 'invalid':
            thread.start()
        heap = E / (name+'-heap.log')
        try:
            proc = subprocess.run([str(BIN), action, str(port), mode, str(cert)],
                cwd=E, env={**os.environ,'HEAPTRC':'log='+str(heap)},
                capture_output=True, text=True, timeout=9)
        finally:
            if action != 'invalid':
                thread.join(6)
        require(not thread.is_alive(), 'fixture still running')
        output = proc.stdout + proc.stderr
        (E/(name+'.log')).write_text(output)
        require(proc.returncode == 0, 'consumer exit')
        require(not errors, str(errors))
        require('0 unfreed memory blocks' in heap.read_text(), 'heap leak or missing report')
        require('fixture-password' not in output and 'fixture-user' not in output, 'secret output')
        if action == 'invalid':
            listener.settimeout(0.1)
            try:
                unexpected, _ = listener.accept()
                unexpected.close()
                raise AssertionError('invalid input reached network')
            except socket.timeout:
                pass
            require('OUTCOME 3 ' in output and 'CODE 0' in output, 'invalid input classification')
        elif action == 'probe':
            require('VERIFIED 1 ' in output and not messages, 'probe')
        else:
            require(('OUTCOME 4 ' if uncertain else 'OUTCOME 1 ') in output, 'acceptance classification')
            require(len(messages)==1, 'message count')
            msg = BytesParser(policy=email.policy.default).parsebytes(messages[0])
            require(not msg.defects, 'MIME defects')
            require(msg['Message-ID']=='<consumer@fixture.invalid>', 'message identity')
            require(msg['Subject']=='Consumer example', 'subject')
            require(msg.get_body(('plain',)).get_content().strip()=='Plain text', 'text')
            require(msg.get_body(('html',)).get_content().strip()=='<p>Consumer example</p>', 'html')
            parts = list(msg.iter_attachments())
            require(len(parts)==1 and parts[0].get_filename()=='example.bin' and parts[0].get_payload(decode=True)==b'\0\1\2\xff', 'attachment')
        print(name, 'PASS')

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    def openssl(*args):
        subprocess.run(['openssl',*args],cwd=root,check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    openssl('req','-x509','-newkey','rsa:2048','-nodes','-days','2','-subj','/CN=fixture CA','-keyout','ca.key','-out','ca.pem','-addext','basicConstraints=critical,CA:TRUE')
    openssl('req','-newkey','rsa:2048','-nodes','-subj','/CN=localhost','-keyout','server.key','-out','server.csr')
    (root/'server.ext').write_text('basicConstraints=critical,CA:FALSE\nextendedKeyUsage=serverAuth\nsubjectAltName=DNS:localhost\n')
    openssl('x509','-req','-in','server.csr','-CA','ca.pem','-CAkey','ca.key','-CAcreateserial','-days','2','-extfile','server.ext','-out','server.pem')
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    ctx.load_cert_chain(root/'server.pem',root/'server.key')
    for mode in ('implicit','starttls'):
        for action in ('invalid','probe','send'):
            exercise(ctx,root/'ca.pem',mode,action)
        exercise(ctx,root/'ca.pem',mode,'send',True)
print('CONSUMER FIXTURE PASS')
