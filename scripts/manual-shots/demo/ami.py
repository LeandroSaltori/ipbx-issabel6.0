"""AMI de DEMONSTRACAO: responde ao painel com os mesmos dados de exemplo do comando asterisk falso. So para as imagens do manual."""
import socketserver, subprocess, sys
class H(socketserver.StreamRequestHandler):
    def handle(self):
        self.wfile.write(b"Asterisk Call Manager/7.0.3\r\n"); a = {}
        for raw in self.rfile:
            l = raw.decode('utf8', 'replace').strip()
            if l:
                k, _, v = l.partition(':'); a[k.strip().lower()] = v.strip(); continue
            act = a.get('action', '').lower()
            if act == 'logoff': return
            if act == 'command':
                o = subprocess.run([sys.argv[1], '-rx', a.get('command', '')], capture_output=True, text=True).stdout
                r = "Response: Success\r\nMessage: Command output follows\r\n" + ''.join('Output: ' + x + '\r\n' for x in o.splitlines() if x.strip()) + '\r\n'
            else: r = "Response: Success\r\nMessage: Ok\r\n\r\n"
            self.wfile.write(r.encode()); a = {}
class S(socketserver.ThreadingTCPServer): allow_reuse_address = True; daemon_threads = True
S(('127.0.0.1', 5038), H).serve_forever()
