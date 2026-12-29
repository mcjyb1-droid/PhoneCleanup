import socketserver,threading,re,base64
H={1:'From: "=?UTF-8?B?7Ie87ZWR?=" <ad@shop.com>\r\nSubject: =?UTF-8?B?KOq0keqzoCkg7Jew66eQ?=\r\n =?UTF-8?B?IO2KueqwgA==?=\r\n\r\n',
2:'From: friend@x.com\r\nSubject: hello (paren) {5}\r\n\r\n',3:'From: N <news@n.com>\r\nSubject: weekly\r\nList-Unsubscribe: <http://x>\r\n\r\n',4:'From: S <s@s.com>\r\nSubject: sale\r\n\r\n'}
def mk(caps,pre):
  class C(socketserver.StreamRequestHandler):
    def handle(s):
      box=set(H);dele={2} if pre else set();w=lambda t:s.wfile.write(t.encode()+b'\r\n')
      w('* OK hi')
      for l in s.rfile:
        l=l.decode().strip();t,c=l.split(' ',1);U=c.upper()
        def ids():
          r=set()
          for p in c.split()[2].split(','):
            a=[int(x) for x in p.split(':')];r|=set(range(a[0],a[-1]+1))
          return r&box
        if U.startswith('LOGIN'):
          if c!='LOGIN "me" "abcdefgh\\"q"': w(t+' NO [AUTHENTICATIONFAILED] bad');continue
        elif U=='CAPABILITY': w('* CAPABILITY IMAP4rev1 '+caps)
        elif U.startswith('LIST'):
          w('* LIST (\\HasNoChildren) "/" "INBOX"');w('* LIST () "/" "&wqTTONVUx3zVaA-"') if 0 else w('* LIST () "/" "'+m('스팸메일함')+'"');w('* LIST () "/" '+('{%d}\r\n'%len(m('휴지통')))+m('휴지통'))
        elif U.startswith('UID SEARCH'): w('* SEARCH '+' '.join(map(str,sorted(dele if 'DELETED' in U else box))))
        elif U.startswith('UID FETCH'):
          for i in sorted(ids()): w('* %d FETCH (UID %d FLAGS (\\Seen) RFC822.SIZE 1234 INTERNALDATE " 9-Dec-2026 01:02:03 +0900" BODY[HEADER.FIELDS (FROM SUBJECT)] {%d}\r\n%s)'%(i,i,len(H[i]),H[i]))
        elif U.startswith('UID MOVE'):
          if 'MOVE' not in caps: w(t+' BAD');continue
          box-=ids()
        elif U.startswith('UID STORE'): dele|=ids()
        elif U.startswith('UID EXPUNGE'): box-=ids()&dele
        elif U=='EXPUNGE': box-=dele
        elif U.startswith('UID COPY') or U.startswith('SELECT'): pass
        elif U=='LOGOUT': w('* BYE')
        w(t+' OK done')
  return C
def m(x): return '&'+base64.b64encode(x.encode('utf-16-be')).decode().rstrip('=').replace('/',',')+'-'
socketserver.ThreadingTCPServer.allow_reuse_address=True
for p,c,d in((9931,'MOVE UIDPLUS',0),(9932,'UIDPLUS',0),(9933,'',0),(9934,'',1)):
  threading.Thread(target=socketserver.ThreadingTCPServer(('127.0.0.1',p),mk(c,d)).serve_forever).start()
