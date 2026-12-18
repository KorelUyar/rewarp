import AppKit
import PDFKit
import WebKit

/// Sets a Word document in pages with WebKit and writes the PDF. Nothing is loaded from outside: no scripts of the page,
/// no network, pictures and fonts are inside the HTML.
@MainActor final class PagePrinter: NSObject, WKNavigationDelegate {
    /// Called from a worker thread; the pages are made on the main thread, a step at a time.
    nonisolated static func write(_ doc: WordDocument, to output: URL, scratch: URL, progress: @escaping @Sendable (Double) -> Void) throws {
        precondition(!Thread.isMainThread)
        final class Box: @unchecked Sendable { var error: Error? }
        let box = Box(), done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) let doc = doc
        let task = Task { @MainActor in
            do { try await PagePrinter().make(doc, output, scratch, progress) } catch { box.error = error }
            done.signal()
        }
        guard done.wait(timeout: .now() + 300) == .success else { task.cancel(); throw RewarpError.failed("pages") }
        if let e = box.error { throw e }
    }

    private var loaded: CheckedContinuation<Void, Error>?
    private var window: NSWindow?
    private struct Laid: Decodable { let pages: Int, top: Double, bottom: Double, y: Double, notes: [[Int]] }

    /// The whole document is laid out once, every page a sheet of paper: pages of one part stand side by side, parts below
    /// each other. Then each sheet becomes a page of the PDF, as text and lines, not as a picture.
    private func make(_ doc: WordDocument, _ output: URL, _ scratch: URL, _ progress: @Sendable (Double) -> Void) async throws {
        _ = NSApplication.shared
        let parts = doc.parts
        // Headers and footers stand in here once to see how tall they are.
        var measure = "", body = "", plan: [[String: Double]] = []
        for (i, p) in parts.enumerated() {
            let w = p.width - p.left - p.right
            for (files, side) in [(p.headers, "h"), (p.footers, "f")] {
                for (kind, f) in files where kind == "default" || (kind == "first" && p.titlePage) || (kind == "even" && doc.evenOdd) {
                    measure += "<div class=\"me\" data-of=\"\(side)\(i)\" data-kind=\"\(kind)\" style=\"width:\(u(w))\">\(doc.around(f, page: 1, total: 1, in: p).html)</div>"
                }
            }
            body += "<div class=\"part\" id=\"b\(i)\">\(p.html)</div>"
            plan.append(["w": p.width, "h": p.height, "t": p.top, "b": p.bottom, "l": p.left, "r": p.right, "hd": p.header, "fd": p.footer].mapValues { $0 * 1.25 })
        }
        let notes = doc.notes.sorted { $0.key < $1.key }.map { "<div data-k=\"\($0.key)\">\($0.value)</div>" }.joined()
        let v = view()
        try await load(v, doc, "\(body)<div id=\"n\">\(notes)</div><div id=\"m\">\(measure)</div>")
        progress(0.3)
        let sent = String(decoding: try JSONEncoder().encode(plan), as: UTF8.self)
        guard let back = try await v.evaluateJavaScript("\(Self.script);layout(\(sent))") as? String, let laid = try? JSONDecoder().decode([Laid].self, from: Data(back.utf8)), laid.count == parts.count else { throw RewarpError.failed("pages") }
        let total = laid.reduce(0) { $0 + $1.pages }
        guard total <= 3000 else { throw RewarpError.failed("pages") }

        // What stands around the text.
        var around = "", number = 0, sheets: [(CGRect, WordDocument.Part)] = []
        for (p, l) in zip(parts, laid) {
            if let s = p.start { number = s - 1 }
            let w = u(p.width - p.left - p.right), x = u(p.left)
            let held = Dictionary(l.notes.filter { !$0.isEmpty }.map { ($0[0], Array($0.dropFirst())) }, uniquingKeysWith: { $0 + $1 })
            for k in 0..<l.pages {
                number += 1
                let kind = k == 0 && p.titlePage ? "first" : doc.evenOdd && number % 2 == 0 ? "even" : "default"
                var inner = k == 0 ? p.paper : ""
                if let f = p.headers[kind] { let a = doc.around(f, page: number, total: total, in: p); inner += a.paper + "<div style=\"position:absolute;left:\(x);width:\(w);top:\(u(p.header))\">\(a.html)</div>" }
                if let f = p.footers[kind] { let a = doc.around(f, page: number, total: total, in: p); inner += a.paper + "<div style=\"position:absolute;left:\(x);width:\(w);bottom:\(u(p.footer))\">\(a.html)</div>" }
                if let n = held[k] { inner += "<div style=\"position:absolute;left:\(x);width:\(w);bottom:\(l.bottom)px\"><div class=\"rule\"></div>\(n.compactMap { doc.notes[$0] }.joined())</div>" }
                let r = CGRect(x: Double(k) * p.width * 1.25, y: l.y, width: p.width * 1.25, height: p.height * 1.25)
                if !inner.isEmpty { around += "<div class=\"pg\" style=\"left:\(r.minX)px;top:\(r.minY)px;width:\(r.width)px;height:\(r.height)px\">\(inner)</div>" }
                sheets.append((r, p))
            }
        }
        if !around.isEmpty {
            _ = try await v.callAsyncJavaScript("const s=document.createElement('style');s.textContent=css;document.head.append(s);const d=document.createElement('div');d.id='a';d.innerHTML=html;document.body.prepend(d);await Promise.all([...document.fonts].map(f=>f.load().catch(()=>0)));await Promise.all([...d.querySelectorAll('img')].map(i=>i.decode().catch(()=>0)));return 1",
                                                arguments: ["html": around, "css": doc.css], contentWorld: .defaultClient)
            _ = try await v.evaluateJavaScript("\(Self.script);tabs(document.getElementById('a'));0")
        }
        progress(0.45)

        guard let c = CGContext(output as CFURL, mediaBox: nil, nil) else { throw RewarpError.failed("pdf") }
        var links: [(Int, CGRect, URL)] = []
        for (i, (r, p)) in sheets.enumerated() {
            try Task.checkCancellation()
            let o = WKPDFConfiguration(); o.rect = r
            let data = try await v.pdf(configuration: o)
            guard let d = CGDataProvider(data: data as CFData).flatMap({ CGPDFDocument($0) }), let page = d.page(at: 1) else { throw RewarpError.failed("pages") }
            var box = CGRect(x: 0, y: 0, width: p.width, height: p.height)
            c.beginPage(mediaBox: &box)
            let from = page.getBoxRect(.mediaBox), k = p.width / from.width
            c.saveGState(); c.scaleBy(x: k, y: k); c.translateBy(x: -from.minX, y: -from.minY); c.drawPDFPage(page); c.restoreGState()
            c.endPage()
            for a in PDFDocument(data: data)?.page(at: 0)?.annotations ?? [] { if let t = a.url { links.append((i, a.bounds.applying(CGAffineTransform(scaleX: k, y: k)), t)) } }
            progress(0.45 + 0.5 * Double(i + 1) / Double(sheets.count))
        }
        c.closePDF()
        // Drawing a page leaves its links behind; they go back on.
        if !links.isEmpty, let d = PDFDocument(url: output) {
            for (n, r, t) in links { let l = PDFAnnotation(bounds: r, forType: .link, withProperties: nil); l.url = t; d.page(at: n)?.addAnnotation(l) }
            let second = scratch.appendingPathComponent("links.pdf")
            if d.write(to: second) { _ = try? FileManager.default.replaceItemAt(output, withItemAt: second) }
        }
        window = nil
    }

    // MARK: WebKit

    private func view() -> WKWebView {
        let c = WKWebViewConfiguration()
        c.defaultWebpagePreferences.allowsContentJavaScript = false
        c.websiteDataStore = .nonPersistent()
        let v = WKWebView(frame: NSRect(x: 0, y: 0, width: 1000, height: 1000), configuration: c)
        v.navigationDelegate = self
        // The view wants a window; this one is never shown.
        let w = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        w.contentView = v
        window = w
        return v
    }

    private func load(_ v: WKWebView, _ doc: WordDocument, _ body: String) async throws {
        let html = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src 'none';img-src data:;font-src data:;style-src 'unsafe-inline'"><style>\(Self.base)\(doc.css)</style></head><body>\(body)</body></html>
        """
        try await withCheckedThrowingContinuation { c in loaded = c; v.loadHTMLString(html, baseURL: nil) }
        _ = try? await v.callAsyncJavaScript("await Promise.all([...document.fonts].map(f=>f.load().catch(()=>0)));await Promise.all([...document.images].map(i=>i.decode().catch(()=>0)));return 1", contentWorld: .defaultClient)
    }

    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { loaded?.resume(); loaded = nil }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { loaded?.resume(throwing: e); loaded = nil }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { loaded?.resume(throwing: e); loaded = nil }
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { loaded?.resume(throwing: RewarpError.failed("web")); loaded = nil }
    /// Only our own page, never a place it points to.
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy { a.request.url?.absoluteString == "about:blank" ? .allow : .cancel }

    private static let base = """
    html,body{margin:0;padding:0;color:#000;background:#fff;-webkit-print-color-adjust:exact;font-family:'Helvetica Neue'}
    .p{white-space:pre-wrap;overflow-wrap:break-word;orphans:2;widows:2}
    .brk,.cb{break-before:column}
    .fl{position:relative}.mb{text-align:center}
    .im{display:inline-block;position:relative;text-indent:0;break-inside:avoid}
    .cut{display:block;position:relative;width:100%;height:100%;overflow:hidden}.cut img{position:absolute;max-width:none}
    .bx{display:block;box-sizing:border-box;width:100%;height:100%;text-indent:0}
    table{border-collapse:collapse;table-layout:fixed;border-spacing:0}td{vertical-align:top;box-sizing:border-box}tr.ns{break-inside:avoid}
    a{color:inherit;text-decoration:inherit}.t{display:inline-block;width:0;text-indent:0}
    .part{position:absolute;column-fill:auto}#n,#m{position:absolute;left:-20000px;top:0}.me{display:flow-root}
    #a{position:absolute;left:0;top:0;z-index:-1}.pg{position:absolute;overflow:hidden}.rule{width:180px;border-top:1px solid #000;margin:4px 0 5px}
    """

    /// Runs from the app, never from the document. `tabs` gives every tab its width; `layout` puts the text on sheets, keeps
    /// headings with their text, repeats table headings and keeps room for footnotes on the page they belong to.
    private static let script = #"""
    function tabs(root){
     for(const p of root.querySelectorAll('[data-s]')){
      const ts=[...p.querySelectorAll('.t')].filter(t=>t.closest('[data-s]')===p);if(!ts.length)continue;
      const ind=+p.dataset.i,step=+p.dataset.d,cs=getComputedStyle(p),rtl=cs.direction==='rtl';
      if(rtl){ts.forEach(t=>t.style.width='24px');continue}
      const st=p.dataset.s?p.dataset.s.split(';').map(s=>{const a=s.split(':');return{x:+a[0],k:a[1],l:a[2]}}):[];
      const side=parseFloat(cs.borderLeftWidth)+parseFloat(cs.paddingLeft);
      ts.forEach((t,i)=>{
       p.style.whiteSpace='pre';
       const box=p.getClientRects()[0],zero=box.left+side-ind,wide=box.right-zero;
       const x=t.getBoundingClientRect().left-zero;
       let s=st.find(s=>s.x>x+0.5);
       if(ind>x+0.5&&(!s||s.x>ind))s={x:ind,k:'left',l:'none'};
       if(!s)s={x:(Math.floor((x+0.5)/step)+1)*step,k:'left',l:'none'};
       let to=s.x,w=to-x;
       if(s.k!=='left'&&s.k!=='start'&&s.k!=='num'){
        to=Math.min(to,wide);
        const r=document.createRange();r.setStartAfter(t);
        let e=ts[i+1],b=[...p.querySelectorAll('br')].find(b=>t.compareDocumentPosition(b)&4);
        if(b&&(!e||b.compareDocumentPosition(e)&4))e=b;
        if(e)r.setEndBefore(e);else r.setEnd(p,p.childNodes.length);
        const f=r.getBoundingClientRect().width;
        w=to-x-(s.k==='center'?f/2:f+0.6);
       }
       w=Math.max(0,w);
       p.style.whiteSpace='';
       if(x+w>wide+1&&s.k==='left'&&x<wide)w=Math.max(4,Math.min(w,wide-x));
       t.style.width=w+'px';
       if(s.l==='dot'||s.l==='middleDot')t.style.borderBottom='1.2px dotted';else if(s.l==='hyphen')t.style.borderBottom='1px dashed';else if(s.l==='underscore'||s.l==='heavy')t.style.borderBottom='1px solid';
      });
     }
    }
    function layout(plan){
     let y=0;const out=[],n=document.getElementById('n');
     plan.forEach((g,i)=>{
      const tall=(side,kind)=>{const e=document.querySelector('.me[data-of="'+side+i+'"][data-kind="'+kind+'"]');return e&&e.textContent.trim()+e.querySelectorAll('img,.bx').length!=='0'?e.getBoundingClientRect().height:0};
      // A header taller than its margin pushes the text down, in Word as here.
      const hd=Math.max(tall('h','default'),tall('h','even')),top=Math.min(g.h/2,Math.max(g.t,hd?g.hd+hd:0)),ft=Math.max(tall('f','default'),tall('f','even'),tall('f','first')),bottom=Math.min(g.h/2,Math.max(g.b,ft?g.fd+ft:0));
      const W=g.w-g.l-g.r,H=g.h-top-bottom,b=document.getElementById('b'+i);
      b.style.cssText='left:'+g.l+'px;top:'+(y+top)+'px;width:'+W+'px;height:'+H+'px;column-width:'+W+'px;column-gap:'+(g.l+g.r)+'px';
      const f=tall('h','first');if(f&&g.hd+f>top){const d=document.createElement('div');d.style.height=Math.min(g.h/2,g.hd+f-top)+'px';b.prepend(d)}
      n.style.width=W+'px';
      const r=sheets(b,g.w,g.l,H,n);
      out.push({pages:r.pages,top:top,bottom:bottom,y:y,notes:r.notes});y+=g.h+40;
     });
     return JSON.stringify(out);
    }
    function sheets(b,P,L,H,n){
     tabs(b);
     const page=x=>Math.floor((x+2)/P),first=e=>{const r=e.getClientRects()[0];return r?page(r.left):-1},last=e=>{const r=e.getClientRects();return r.length?page(r[r.length-1].left):-1},top=b.getBoundingClientRect().top;
     const heads=[...b.querySelectorAll('thead')].filter(h=>!h.parentElement.parentElement.closest('table')),fn=[...b.querySelectorAll('.fn')],kn=[...b.querySelectorAll('.kn')].filter(p=>!p.closest('td'));
     const at=e=>first(e.querySelector('.p')||e),tidy=k=>{
      // A heading that would stand alone at the end of a page moves along.
      for(const p of kn){const q=p.nextElementSibling;if(!q||p.classList.contains('brk')||last(p)!==k)continue;
       if(at(q)>k&&!q.classList.contains('brk')&&!q.classList.contains('cb')){let e=p;while(e.previousElementSibling&&e.previousElementSibling.classList.contains('kn')&&first(e.previousElementSibling)===first(p))e=e.previousElementSibling;
        if(e.previousElementSibling&&first(e.previousElementSibling)>=first(e)&&e.getClientRects()[0].top>top+1)e.classList.add('brk')}}
      // A row whose frame starts on this page and its text on the next belongs to the next.
      for(const t of b.querySelectorAll('table')){if(t.parentElement.closest('table')||first(t)>k||last(t)<=k)continue;
       const r=[...t.rows].find(r=>r.cells[0]&&first(r.cells[0])===k&&at(r)>k);
       if(r&&r.parentElement.tagName!=='THEAD'){if(r===t.rows[0])t.classList.add('brk');else split(r)}}
      for(let i=0;i<heads.length;i++){const h=heads[i],t=h.parentElement,rows=[...t.rows].filter(r=>r.parentElement!==h);
       if(!rows.length||at(rows[0])>k||at(rows[rows.length-1])<=k)continue;
       const j=rows.findIndex(r=>at(r)>k);if(j>0)split(rows[j])}};
     // Columns only break between blocks, so a table that has to go on elsewhere becomes two.
     const split=r=>{const t=r.closest('table'),n=t.cloneNode(false),c=t.querySelector(':scope>colgroup'),h=t.querySelector(':scope>thead'),o=document.createElement('tbody');
      if(c)n.append(c.cloneNode(true));if(h){const x=h.cloneNode(true);n.append(x);heads.push(x)}n.append(o);
      const all=[...t.rows],at=all.indexOf(r);all.slice(at).forEach(x=>o.append(x));n.style.marginTop='0';n.classList.add('brk');t.after(n);return n};
     const notes=[],high=f=>{const d=n.querySelector('[data-k="'+f.dataset.n+'"]');return d?d.getBoundingClientRect().height:0};
     const end=()=>{const a=b.querySelectorAll('.p');return a.length?last(a[a.length-1]):0};
     if(fn.length||kn.length||b.querySelector('table'))for(let k=0;k<=end()&&k<3000;k++){
      const here=()=>fn.filter(f=>first(f)===k),refs=here();
      if(refs.length){
       // Notes in order, as long as their own line still fits above them.
       let room=H-12,some=false;
       for(const f of refs){const h=high(f);if(some&&f.getClientRects()[0].bottom-top>room-h+1)break;room-=h;some=true}
       cut(b,k,top+Math.max(room,H*0.2),page,first,split);
      }
      tidy(k);
      if(refs.length)notes.push([k,...here().map(f=>+f.dataset.n)]);
     }
     // The last sheet with something on it.
     let pages=1;const w=document.createTreeWalker(b,NodeFilter.SHOW_ELEMENT);let e;
     while(e=w.nextNode()){if(e.classList.contains('p')||e.tagName==='TR'||e.tagName==='IMG'||e.classList.contains('brk'))for(const r of e.getClientRects())if(r.height>0||e.classList.contains('brk'))pages=Math.max(pages,page(r.left+(e.tagName==='IMG'?0:0))+1)}
     return{pages:pages,notes:notes};
    }
    function cut(b,k,limit,page,first,split){
     const push=e=>{let r=e.closest('tr');while(r&&r.parentElement.closest('tr'))r=r.parentElement.closest('tr');
      if(r){if(r.previousElementSibling)split(r);else r.closest('table').classList.add('brk');return}
      while(e.previousElementSibling&&e.previousElementSibling.classList.contains('kn')&&first(e.previousElementSibling)===k)e=e.previousElementSibling;e.classList.add('brk')};
     for(const p of b.querySelectorAll('.p')){
      const mine=[...p.getClientRects()].filter(r=>r.height>0&&page(r.left)===k);
      if(!mine.length||mine[mine.length-1].bottom<=limit+0.5)continue;
      if(p.closest('td')||p.querySelector('.im')){push(p);return}
      // The first line that reaches into the notes.
      const w=document.createTreeWalker(p,NodeFilter.SHOW_TEXT),r=document.createRange();let t,lines=0,y=-1e9;
      while(t=w.nextNode()){for(let i=0;i<t.length;i++){
        r.setStart(t,i);r.setEnd(t,i+1);const q=r.getClientRects()[0];if(!q||!q.width)continue;
        const c=page(q.left);if(c<k)continue;
        if(c>k)return;
        if(q.bottom>y+q.height*0.6){lines++;y=q.bottom}
        if(q.bottom>limit+0.5){
         if(lines<=2&&first(p)===k){push(p);return}
         const z=document.createRange();z.setStart(t,i);z.setEnd(p,p.childNodes.length);
         const rest=p.cloneNode(false);rest.appendChild(z.extractContents());
         rest.style.marginTop='0';rest.style.textIndent='0';rest.classList.add('brk');
         if(getComputedStyle(p).textAlign==='justify')p.style.textAlignLast='justify';
         p.after(rest);return}}}
      return}
    }
    """#
}
