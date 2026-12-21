"""Loopback-only fake OpenRouter used to exercise the packaged app without credits."""
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import time

PNG = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2ZkAAAAASUVORK5CYII='


class Handler(BaseHTTPRequestHandler):
    def response(self, payload, status=200):
        data = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        try:
            self.wfile.write(data)
        except BrokenPipeError:
            pass

    def do_GET(self):
        if self.path.endswith('/images/models'):
            self.response({'data': [{'id': 'test/cloud-image', 'name': 'Mock Cloud Image', 'supported_parameters': {'seed': {'type': 'boolean'}, 'aspect_ratio': {'type': 'enum', 'values': ['1:1', '4:3']}}}]})
        else:
            self.response({'endpoints': [{'pricing': [{'billable': 'output_image', 'unit': 'image', 'cost_usd': 0.02}]}]})

    def do_POST(self):
        payload = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        print(f'Mock POST {self.path} model={payload.get("model")}', flush=True)
        if self.path.endswith('/chat/completions'):
            self.response({'choices': [{'message': {'content': 'mock cloud filename'}}]})
        elif self.path.endswith('/images'):
            if payload.get('prompt') == 'cancel smoke test':
                time.sleep(10)
            self.response({'data': [{'b64_json': PNG, 'media_type': 'image/png'}], 'seed': payload.get('seed') or 77, 'usage': {'cost': 0.02}})
        else:
            self.response({'error': 'unknown mock endpoint'}, 404)


if __name__ == '__main__':
    ThreadingHTTPServer(('127.0.0.1', 48763), Handler).serve_forever()
