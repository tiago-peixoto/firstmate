import http.server,json,sys,time,os
port,modef,log=int(sys.argv[1]),sys.argv[2],sys.argv[3]
class H(http.server.BaseHTTPRequestHandler):
    protocol_version='HTTP/1.1'
    def log_message(s,*a):pass
    def send(s,c,b,t='application/json'):
        s.send_response(c);s.send_header('content-type',t);s.send_header('content-length',str(len(b)))
        if c>=400:s.send_header('x-should-retry','false')
        s.end_headers();s.wfile.write(b)
    def do_HEAD(s):s.send(200,b'')
    def do_GET(s):s.send(404,b'{}')
    def do_POST(s):
        n=int(s.headers.get('content-length',0));raw=s.rfile.read(n)
        try:body=json.loads(raw)
        except Exception:body={}
        if not s.path.startswith('/v1/messages') or 'count_tokens' in s.path:return s.send(404,b'{}')
        mode=open(modef).read().strip()
        main=bool(body.get('tools'))
        open(log,'a').write(f"{time.strftime('%H:%M:%S')} POST /v1/messages {'main-turn' if main else 'side'} -> {mode}\n")
        if mode!='200':
            ty={'401':'authentication_error','500':'api_error'}[mode]
            return s.send(int(mode),json.dumps({'type':'error','error':{'type':ty,'message':'lab emulator '+mode}}).encode())
        m={'id':'msg_lab','type':'message','role':'assistant','model':body.get('model'),'content':[],'stop_reason':None,'stop_sequence':None,'usage':{'input_tokens':10,'output_tokens':1}}
        t='Lab turn completed.'
        ev=[('message_start',{'message':m}),('content_block_start',{'index':0,'content_block':{'type':'text','text':''}}),('content_block_delta',{'index':0,'delta':{'type':'text_delta','text':t}}),('content_block_stop',{'index':0}),('message_delta',{'delta':{'stop_reason':'end_turn','stop_sequence':None},'usage':{'output_tokens':5}}),('message_stop',{})]
        if body.get('stream'):
            s.send(200,''.join(f"event: {k}\ndata: {json.dumps({'type':k,**v})}\n\n" for k,v in ev).encode(),'text/event-stream')
        else:
            m.update(content=[{'type':'text','text':t}],stop_reason='end_turn');s.send(200,json.dumps(m).encode())
http.server.ThreadingHTTPServer(('127.0.0.1',port),H).serve_forever()
