"""Independent SMTP/TLS oracle, ephemeral loopback, no relay or real addresses."""
import base64
import datetime
import email.policy
import os
import pathlib
import socket
import ssl
import subprocess
import sys
import tempfile
import threading
import unittest
from email.parser import BytesParser

BIN = pathlib.Path(sys.argv.pop(1)).resolve()
EVIDENCE = pathlib.Path(sys.argv.pop(1)).resolve()


class FixtureTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.dir = pathlib.Path(cls.tmp.name)
        def run(*args):
            result = subprocess.run(["openssl", *args], cwd=cls.dir,
                                    capture_output=True, text=True)
            if result.returncode:
                raise RuntimeError(f"OpenSSL {args[0]} failed: {result.stderr.strip()}")
            return result.stdout
        for name in ("ca", "other"):
            run("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2",
                "-subj", "/CN=" + name, "-keyout", name + ".key", "-out", name + ".pem",
                "-addext", "basicConstraints=critical,CA:TRUE")
        for name in ("server", "cnonly", "expired", "sni"):
            run("req", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=localhost",
                "-keyout", name+".key", "-out", name+".csr")
            ext = cls.dir / (name+".ext")
            ext.write_text("basicConstraints=critical,CA:FALSE\nextendedKeyUsage=serverAuth\n"
                           + (("subjectAltName=DNS:relay.fixture.invalid\n" if name=="sni" else "subjectAltName=DNS:localhost\n") if name!="cnonly" else ""))
            if name != "expired":
                run("x509", "-req", "-in", name+".csr", "-CA", "ca.pem", "-CAkey", "ca.key",
                    "-CAcreateserial", "-days", "2",
                    "-extfile", ext.name, "-out", name+".pem")
            else:
                # Explicit past validity works with old and new OpenSSL;
                # no dependency on acceptance of -days 0 or sleep timing.
                (cls.dir/"index.txt").touch()
                (cls.dir/"serial").write_text("1000\n")
                (cls.dir/"ca.cnf").write_text(
                    "[ca]\ndefault_ca=fixture\n[fixture]\n"
                    "database=index.txt\nserial=serial\nnew_certs_dir=.\n"
                    "certificate=ca.pem\nprivate_key=ca.key\n"
                    "default_md=sha256\npolicy=policy\n"
                    "[policy]\ncommonName=supplied\n")
                ext.write_text("[leaf]\n"+ext.read_text())
                now = datetime.datetime.now(datetime.timezone.utc)
                start = (now-datetime.timedelta(days=2)).strftime("%Y%m%d%H%M%SZ")
                end = (now-datetime.timedelta(days=1)).strftime("%Y%m%d%H%M%SZ")
                run("ca", "-batch", "-config", "ca.cnf",
                    "-startdate", start, "-enddate", end, "-extfile", ext.name,
                    "-extensions", "leaf", "-in", name+".csr",
                    "-out", name+".pem", "-notext")
                # Independently prove the leaf is valid except for time.
                run("verify", "-no_check_time", "-purpose", "sslserver",
                    "-verify_hostname", "localhost", "-CAfile", "ca.pem", "expired.pem")
                check = subprocess.run(["openssl", "x509", "-in", "expired.pem",
                                        "-noout", "-checkend", "0"], cwd=cls.dir,
                                       capture_output=True, text=True)
                if check.returncode != 1:
                    raise RuntimeError("Expired certificate fixture not expired")

    def exercise(self, name, mode="starttls", auth="plain", fault="", ca="ca",
                 host="localhost", cert="server", expected=1, long_auth=False, login_only=False,
                 auth_only=False):
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.minimum_version = ssl.TLSVersion.TLSv1_2
        ctx.load_cert_chain(self.dir/(cert+".pem"), self.dir/(cert+".key"))
        observed_sni=[]
        ctx.set_servername_callback(lambda sock, name, context: observed_sni.append(name))
        listener = socket.socket()
        listener.bind(("127.0.0.1", 0))
        listener.listen(1)
        listener.settimeout(4)
        port = listener.getsockname()[1]
        errors, events, messages = [], [], []

        def send(conn, data):
            conn.sendall(data)

        def line(conn):
            data = bytearray()
            while not data.endswith(b"\r\n"):
                byte = conn.recv(1)
                if not byte:
                    return bytes(data)
                data.extend(byte)
                if len(data)>2050:
                    raise AssertionError("line too long")
            return bytes(data)

        def expect(conn, data):
            actual = line(conn)
            if actual != data:
                raise AssertionError("unexpected command (redacted)")
            events.append(data.split(b" ")[0].strip().decode("ascii"))

        def server():
            conn = None
            try:
                conn, _ = listener.accept()
                conn.settimeout(5)
                if mode=="implicit":
                    conn = ctx.wrap_socket(conn, server_side=True)
                send(conn,b"220 fixture\r\n")
                expect(conn,b"EHLO fixture.invalid\r\n")
                if mode=="starttls":
                    if fault=="missing_starttls":
                        send(conn,b"250-fixture\r\n250 XSTARTTLS\r\n")
                        if line(conn): raise AssertionError("unexpected cleartext command")
                        return
                    send(conn,b"250-fixture\r\n250-AUTH PLAIN LOGIN\r\n250 STARTTLS\r\n")
                    expect(conn,b"STARTTLS\r\n")
                    send(conn,b"220 upgrade\r\n")
                    conn = ctx.wrap_socket(conn,server_side=True)
                    if fault in ("tls_reject","cnonly"):
                        if line(conn):
                            raise AssertionError("command sent after invalid TLS")
                        return
                    expect(conn,b"EHLO fixture.invalid\r\n")
                if fault=="missing_auth":
                    send(conn,b"250-fixture\r\n250 XAUTH PLAIN LOGIN\r\n")
                    if line(conn): raise AssertionError("unexpected AUTH")
                    return
                send(conn,b"250-fixture\r\n250 AUTH LOGIN\r\n" if login_only
                     else b"250-fixture\r\n250 AUTH PLAIN LOGIN\r\n")
                if auth=="probe":
                    expect(conn,b"QUIT\r\n")
                    return
                if auth=="plain" or (auth=="auto" and not login_only):
                    if long_auth:
                        expect(conn,b"AUTH PLAIN\r\n")
                        send(conn,b"334 \r\n")
                        if line(conn)!=base64.b64encode(b"\x00fixture-user\x00"+b"p"*1024)+b"\r\n":
                            raise AssertionError("incorrect long SASL response")
                    else:
                        expect(conn,b"AUTH PLAIN "+base64.b64encode(b"\x00fixture-user\x00fixture-password")+b"\r\n")
                    if fault=="auth_reject":
                        send(conn,b"535 denied\r\n")
                        if line(conn): raise AssertionError("unexpected command after rejection")
                        return
                    send(conn,b"235 ok\r\n")
                elif auth=="login" or (auth=="auto" and login_only):
                    expect(conn,b"AUTH LOGIN\r\n")
                    send(conn,b"334 VXNlcm5hbWU6\r\n")
                    if line(conn)!=base64.b64encode(b"fixture-user")+b"\r\n":
                        raise AssertionError("bad login user")
                    send(conn,b"334 UGFzc3dvcmQ6\r\n")
                    if line(conn)!=base64.b64encode(b"fixture-password")+b"\r\n":
                        raise AssertionError("bad login password")
                    send(conn,b"235 ok\r\n")
                if auth_only:
                    expect(conn,b"QUIT\r\n")
                    return
                expect(conn,b"MAIL FROM:<sender@fixture.invalid>\r\n")
                send(conn,b"250 ok\r\n")
                expect(conn,b"RCPT TO:<receiver@fixture.invalid>\r\n")
                if fault=="rcpt_reject":
                    send(conn,b"550 denied\r\n")
                    if line(conn): raise AssertionError("unexpected DATA")
                    return
                send(conn,b"250 ok\r\n")
                expect(conn,b"DATA\r\n")
                send(conn,b"354 send\r\n")
                body = bytearray()
                while True:
                    data = line(conn)
                    if data==b".\r\n":
                        break
                    if not data:
                        raise AssertionError("missing terminator")
                    if data.startswith(b".") and not data.startswith(b".."):
                        raise AssertionError("unstuffed line")
                    body.extend(data[1:] if data.startswith(b"..") else data)
                    if len(body)>16*1024*1024:
                        raise AssertionError("wire limit")
                messages.append(bytes(body))
                if fault=="lost_final":
                    return
                if fault=="final_451":
                    send(conn,b"451 later\r\n")
                    return
                if fault=="final_550":
                    send(conn,b"550 denied\r\n")
                    return
                if fault=="bad_final":
                    send(conn,b"251 unexpected\r\n")
                    return
                send(conn,b"250 accepted\r\n")
                if fault!="lost_quit":
                    expect(conn,b"QUIT\r\n")
                    # Client may already be closing after best-effort QUIT.
            except (ssl.SSLError, ConnectionError) as exc:
                if fault not in ("tls_reject","cnonly"):
                    errors.append(type(exc).__name__)
            except Exception as exc:
                errors.append(str(exc))
            finally:
                if conn is not None:
                    conn.close()
                listener.close()

        thread = threading.Thread(target=server)
        thread.start()
        heap = EVIDENCE/(name+"-heap.log")
        heap.unlink(missing_ok=True)
        try:
            proc = subprocess.run(
                [str(BIN),"--delivery",str(port),mode,str(self.dir/(ca+".pem")),host,auth,"auth-only" if auth_only else ("long-auth" if long_auth else "valid")],
                cwd=EVIDENCE, capture_output=True, text=True, timeout=9,
                env={**os.environ,"HEAPTRC":"log="+str(heap)})
        finally:
            thread.join(6)
            self.assertFalse(thread.is_alive())
        output = proc.stdout+proc.stderr
        (EVIDENCE/(name+".log")).write_text(output)
        self.assertNotIn("fixture-password",output)
        self.assertNotIn("fixture-user",output)
        self.assertNotIn(base64.b64encode(b"fixture-password").decode(),output)
        self.assertNotIn(base64.b64encode(b"\x00fixture-user\x00fixture-password").decode(),output)
        self.assertEqual(proc.returncode,0,output)
        self.assertIn("0 unfreed memory blocks",heap.read_text())
        self.assertEqual(errors,[])
        if cert=="sni":
            self.assertEqual(observed_sni,["relay.fixture.invalid"])
        if auth=="probe":
            self.assertIn("VERIFIED "+str(expected)+" ",output)
            self.assertEqual(messages,[])
            if expected==1:
                self.assertIn("PLAIN "+str(int(not login_only))+" LOGIN 1 ",output)
            return
        if auth_only:
            self.assertIn("AUTHENTICATED "+str(expected)+" ",output)
            self.assertIn("VERIFIED "+str(int(fault not in ("tls_reject","cnonly","missing_starttls")))+" ",output)
            self.assertEqual(messages,[])
            if expected==1:
                self.assertIn("CODE 235 ",output)
            elif fault=="auth_reject":
                self.assertIn("CODE 535 ",output)
            return
        self.assertIn("OUTCOME "+str(expected)+" ",output)
        if expected==1 or fault in ("lost_final","bad_final","final_451","final_550"):
            self.assertEqual(len(messages),1)
            msg = BytesParser(policy=email.policy.default).parsebytes(messages[0])
            self.assertEqual(msg.defects,[])
            self.assertEqual(str(msg["Subject"]),"Caffè")
            self.assertEqual(msg["Message-ID"],"<stable-123@fixture.invalid>")
            self.assertEqual(msg["To"],"receiver@fixture.invalid")
            self.assertEqual(msg["From"].addresses[0].display_name,"SMTP Test Café")
            self.assertEqual(msg["From"].addresses[0].addr_spec,"sender@fixture.invalid")
            self.assertIsNotNone(msg["Date"].datetime)
            self.assertEqual(msg.get_body(("plain",)).get_content(),"plain\r\n.dot\r\n.\r\n")
            self.assertEqual(msg.get_body(("html",)).get_content(),"<p>café</p>")
            attachments=list(msg.iter_attachments())
            self.assertEqual(len(attachments),1)
            self.assertEqual(attachments[0].get_filename(),"fixture.bin")
            self.assertEqual(attachments[0].get_payload(decode=True),b"\x00\x01\x02\xff")
        else:
            self.assertEqual(messages,[])

    def test_invalid_header_no_connection(self):
        with socket.socket() as listener:
            listener.bind(("127.0.0.1",0))
            listener.listen(1)
            listener.settimeout(.2)
            heap=EVIDENCE/"invalid-header-heap.log"
            heap.unlink(missing_ok=True)
            proc=subprocess.run([str(BIN),"--delivery",str(listener.getsockname()[1]),
                "starttls",str(self.dir/"ca.pem"),"localhost","plain","invalid"],
                cwd=EVIDENCE,capture_output=True,text=True,timeout=5,
                env={**os.environ,"HEAPTRC":"log="+str(heap)})
            output=proc.stdout+proc.stderr
            (EVIDENCE/"invalid-header.log").write_text(output)
            self.assertEqual(proc.returncode,0,output)
            self.assertIn("OUTCOME 3 ",output)
            self.assertIn("0 unfreed memory blocks",heap.read_text())
            with self.assertRaises(socket.timeout):
                listener.accept()

    def test_live_dns_mismatch_before_connect(self):
        # localhost resolves internally to loopback; a different approved
        # documentation IP must fail before any TCP connection.
        heap=EVIDENCE/"live-dns-denied-heap.log"
        heap.unlink(missing_ok=True)
        proc=subprocess.run([str(BIN),"--relay-live"],
            input="localhost\n192.0.2.1\n587\nstarttls\nfixture.invalid\n\ncheck\n",
            cwd=EVIDENCE,capture_output=True,text=True,timeout=5,
            env={**os.environ,"HEAPTRC":"log="+str(heap)})
        output=proc.stdout+proc.stderr
        (EVIDENCE/"live-dns-denied.log").write_text(output)
        self.assertEqual(proc.returncode,1,output)
        self.assertIn("VERIFIED 0 PLAIN 0 LOGIN 0 PHASE 0 CODE 0 IO 4",output)
        self.assertIn("0 unfreed memory blocks",heap.read_text())

    def test_matrix(self):
        cases=[
            dict(name="implicit-plain",mode="implicit"),
            dict(name="probe-implicit",mode="implicit",auth="probe"),
            dict(name="probe-starttls",auth="probe",login_only=True),
            dict(name="probe-wrong-ca",auth="probe",ca="other",fault="tls_reject",expected=0),
            dict(name="auth-only-plain",auth="auto",auth_only=True),
            dict(name="auth-only-login",mode="implicit",auth="auto",login_only=True,auth_only=True),
            dict(name="auth-only-reject",auth="auto",fault="auth_reject",auth_only=True,expected=0),
            dict(name="auth-only-wrong-ca",auth="auto",fault="tls_reject",ca="other",auth_only=True,expected=0),
            dict(name="auth-only-no-capability",auth="auto",fault="missing_auth",auth_only=True,expected=0),
            dict(name="auto-plain",auth="auto"),
            dict(name="auto-login",auth="auto",login_only=True),
            dict(name="auto-reject-no-fallback",auth="auto",fault="auth_reject",expected=3),
            dict(name="plain-long-secret",long_auth=True),
            dict(name="sni-implicit",mode="implicit",host="relay.fixture.invalid",cert="sni"),
            dict(name="sni-starttls",host="relay.fixture.invalid",cert="sni"),
            dict(name="starttls-login",auth="login"),
            dict(name="implicit-noauth",mode="implicit",auth="none"),
            dict(name="missing-starttls",fault="missing_starttls",expected=0),
            dict(name="missing-auth",fault="missing_auth",expected=0),
            dict(name="wrong-host",host="wrong.example",fault="tls_reject",expected=0),
            dict(name="wrong-ca",ca="other",fault="tls_reject",expected=0),
            dict(name="cn-only",cert="cnonly",fault="cnonly",expected=0),
            dict(name="expired",cert="expired",fault="tls_reject",expected=0),
            dict(name="auth-reject",fault="auth_reject",expected=3),
            dict(name="rcpt-reject",fault="rcpt_reject",expected=3),
            dict(name="final-451",fault="final_451",expected=2),
            dict(name="final-550",fault="final_550",expected=3),
            dict(name="lost-final",fault="lost_final",expected=4),
            dict(name="bad-final",fault="bad_final",expected=4),
            dict(name="lost-quit",fault="lost_quit"),
        ]
        for case in cases:
            with self.subTest(case=case["name"]):
                self.exercise(**case)


if __name__=="__main__":
    unittest.main(verbosity=2)
