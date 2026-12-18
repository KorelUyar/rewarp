# Ten realistic Word files, all invented. Built on the template Word itself starts from (python-docx).
import io, re, sys, zipfile, os
from docx import Document
from docx.shared import Pt, Cm, RGBColor, Emu
from docx.enum.text import WD_ALIGN_PARAGRAPH as A, WD_BREAK, WD_TAB_ALIGNMENT as T, WD_TAB_LEADER as L, WD_COLOR_INDEX as H
from docx.enum.section import WD_SECTION, WD_ORIENT
from docx.enum.table import WD_TABLE_ALIGNMENT
from docx.oxml import parse_xml, OxmlElement
from docx.oxml.ns import qn, nsdecls
import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt
from PIL import Image
out=sys.argv[1]
PHOTO=os.environ.get('REWARP_SAMPLE_PHOTO', 'photo.jpg')   # any landscape photo
def photo(w=1200,crop=None):
    im=Image.open(PHOTO).convert('RGB')
    if crop: W,h=im.size; im=im.crop((0,int(h*crop[0]),W,int(h*crop[1])))
    im.thumbnail((w,w)); b=io.BytesIO(); im.save(b,'JPEG',quality=86); b.seek(0); return b
def chart():
    f,a=plt.subplots(figsize=(6,3),dpi=160); a.bar(['Jan','Feb','Mar','Apr','May','Jun'],[12,14,19,27,33,41],color='#2f6db5'); a.set_ylabel('Mean flow (m³/s)'); [a.spines[s].set_visible(False) for s in('top','right')]
    b=io.BytesIO(); f.savefig(b,bbox_inches='tight'); plt.close(f); b.seek(0); return b
def field(p,code,txt='1'):
    for t,v in(('begin',None),('instr',code),('separate',None),('t',txt),('end',None)):
        r=p.add_run()
        if t=='instr': e=OxmlElement('w:instrText'); e.set(qn('xml:space'),'preserve'); e.text=v; r._r.append(e)
        elif t=='t': r.text=v
        else: e=OxmlElement('w:fldChar'); e.set(qn('w:fldCharType'),t); r._r.append(e)
def a4(d,l=2.5,r=2.5,t=2.5,b=2):
    s=d.sections[0]; s.page_width,s.page_height=Cm(21),Cm(29.7); s.left_margin,s.right_margin,s.top_margin,s.bottom_margin=Cm(l),Cm(r),Cm(t),Cm(b); return s
def shade(c,x): c._tc.get_or_add_tcPr().append(parse_xml(f'<w:shd {nsdecls("w")} w:val="clear" w:fill="{x}"/>'))
def link(p,url,t):
    rid=p.part.relate_to(url,'http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink',is_external=True)
    p._p.append(parse_xml(f'<w:hyperlink {nsdecls("w","r")} r:id="{rid}"><w:r><w:rPr><w:color w:val="0563C1"/><w:u w:val="single"/></w:rPr><w:t>{t}</w:t></w:r></w:hyperlink>'))
LOREM=["Rivers carry more than water. They move sand, seeds and heat, and they connect places that would otherwise have little to do with each other. Anyone who wants to understand a valley should begin with its river.",
"The gauge at the old bridge has been read every morning since 1921. The early entries are handwritten, and some pages are missing, but the series is long enough to show how the seasons have shifted.",
"In spring the snow melts earlier than it did a generation ago. The highest flow now comes in late May instead of mid-June, and the summers in between are noticeably drier.",
"Farmers along the lower reach have adapted. Some have changed crops, others share a pump. Neither solution is perfect, but both show that people react faster than the official plans assume."]
def footnotes(path,notes):
    # python-docx has no footnotes: add the part the way Word writes it
    z=zipfile.ZipFile(path); f={n:z.read(n) for n in z.namelist()}; z.close()
    W='xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"'
    x=f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:footnotes {W}><w:footnote w:type="separator" w:id="-1"><w:p><w:r><w:separator/></w:r></w:p></w:footnote><w:footnote w:type="continuationSeparator" w:id="0"><w:p><w:r><w:continuationSeparator/></w:r></w:p></w:footnote>'
    for i,n in enumerate(notes,1): x+=f'<w:footnote w:id="{i}"><w:p><w:pPr><w:spacing w:after="0" w:line="240" w:lineRule="auto"/></w:pPr><w:r><w:rPr><w:sz w:val="18"/><w:vertAlign w:val="superscript"/></w:rPr><w:footnoteRef/></w:r><w:r><w:rPr><w:sz w:val="18"/></w:rPr><w:t xml:space="preserve"> {n}</w:t></w:r></w:p></w:footnote>'
    f['word/footnotes.xml']=(x+'</w:footnotes>').encode()
    f['[Content_Types].xml']=f['[Content_Types].xml'].replace(b'</Types>',b'<Override PartName="/word/footnotes.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.footnotes+xml"/></Types>')
    r='word/_rels/document.xml.rels'; f[r]=f[r].replace(b'</Relationships>',b'<Relationship Id="rIdFn" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/footnotes" Target="footnotes.xml"/></Relationships>')
    with zipfile.ZipFile(path,'w',zipfile.ZIP_DEFLATED) as o: [o.writestr(k,v) for k,v in f.items()]
def note(p,i): p._p.append(parse_xml(f'<w:r {nsdecls("w")}><w:rPr><w:vertAlign w:val="superscript"/></w:rPr><w:footnoteReference w:id="{i}"/></w:r>'))

# 1 school paper
d=Document(); s=a4(d); st=d.styles; st['Normal'].font.name='Times New Roman'; st['Normal'].font.size=Pt(12); st['Normal'].paragraph_format.line_spacing=1.5; st['Normal'].paragraph_format.space_after=Pt(8)
s.different_first_page_header_footer=True
p=s.header.paragraphs[0]; p.text='The Aare in spring\tGeography, class 3b'; p=s.footer.paragraphs[0]; p.alignment=A.CENTER; p.add_run('Page '); field(p,' PAGE '); p.add_run(' of '); field(p,' NUMPAGES ','4')
for _ in range(5): d.add_paragraph()
p=d.add_paragraph('The Aare in spring',style='Title'); p=d.add_paragraph('How earlier snowmelt changes a river',style='Subtitle')
d.add_paragraph('Term paper in geography\nLina Keller, class 3b\n14 May 2026'); d.add_page_break()
d.add_heading('Contents',1)
for t,n in(('1 Introduction','3'),('2 Method','3'),('3 Results','4'),('4 Conclusion','5')):
    p=d.add_paragraph(); p.paragraph_format.tab_stops.add_tab_stop(Cm(16),T.RIGHT,L.DOTS); p.add_run(t+'\t'+n)
d.add_page_break(); d.add_heading('1 Introduction',1); p=d.add_paragraph(LOREM[0]); note(p,1); d.add_paragraph(LOREM[1]).alignment=A.JUSTIFY
d.add_heading('2 Method',1); d.add_heading('2.1 Data',2); p=d.add_paragraph(LOREM[1]); note(p,2)
for t in('Daily readings from 1921 to 2025','Snow depth at three stations','Interviews with four farmers'): d.add_paragraph(t,style='List Bullet')
d.add_heading('2.2 Steps',2)
for t in('Digitise the handwritten pages','Fill gaps with the neighbouring gauge','Compare the decades'): d.add_paragraph(t,style='List Number')
d.add_heading('3 Results',1); d.add_paragraph(LOREM[2]); d.add_picture(chart(),width=Cm(14)); d.paragraphs[-1].alignment=A.CENTER; d.add_paragraph('Figure 1: Mean monthly flow, 2016 to 2025',style='Caption').alignment=A.CENTER
t=d.add_table(rows=1,cols=4,style='Light Grid Accent 1')
for c,x in zip(t.rows[0].cells,('Decade','Peak month','Peak flow','Days below 5 m³/s')): c.text=x
for r in(('1921–1930','June','38 m³/s','11'),('1971–1980','June','36 m³/s','17'),('2016–2025','May','41 m³/s','34')):
    for c,x in zip(t.add_row().cells,r): c.text=x
d.add_paragraph('Table 1: Peak flow by decade',style='Caption'); d.add_heading('4 Conclusion',1)
for x in LOREM*2: d.add_paragraph(x).alignment=A.JUSTIFY
d.add_paragraph('A valley should begin with its river.',style='Intense Quote'); f=f'{out}/01-school-paper.docx'; d.save(f); footnotes(f,['Field notes, March 2026.','The station was moved by 40 metres in 1958; the readings were corrected.'])

# 2 CV
d=Document(); a4(d,2,2,1.8,1.8); d.styles['Normal'].font.name='Calibri'; d.styles['Normal'].font.size=Pt(10.5); d.styles['Normal'].paragraph_format.space_after=Pt(3)
t=d.add_table(rows=1,cols=2); t.autofit=False
a,b=t.rows[0].cells; a.width,b.width=Cm(12.5),Cm(4.5); p=a.paragraphs[0]; r=p.add_run('Nora Baumann'); r.bold=True; r.font.size=Pt(26); r.font.color.rgb=RGBColor(0x1f,0x3a,0x5f)
p=a.add_paragraph(); r=p.add_run('Product designer'); r.font.size=Pt(14); r.font.color.rgb=RGBColor(0x66,0x70,0x7a); a.add_paragraph('Seestrasse 12, 8002 Zürich · 079 555 01 23 · nora@example.com')
p=b.paragraphs[0]; p.alignment=A.RIGHT; p.add_run().add_picture(photo(500,(0.1,0.9)),width=Cm(3.6))
def sec(x):
    p=d.add_paragraph(); p.paragraph_format.space_before=Pt(12); r=p.add_run(x.upper()); r.bold=True; r.font.size=Pt(11); r.font.color.rgb=RGBColor(0x1f,0x3a,0x5f); p._p.get_or_add_pPr().append(parse_xml(f'<w:pBdr {nsdecls("w")}><w:bottom w:val="single" w:sz="8" w:space="2" w:color="1F3A5F"/></w:pBdr>'))
def job(y,ti,co,xs):
    t=d.add_table(rows=1,cols=2); t.autofit=False; a,b=t.rows[0].cells; a.width,b.width=Cm(3.5),Cm(13.5); a.text=y; p=b.paragraphs[0]; p.add_run(ti).bold=True; p.add_run(', '+co).italic=True
    for x in xs: b.add_paragraph(x,style='List Bullet')
sec('Experience'); job('2022 to now','Senior designer','Nordlicht AG, Zürich',['Led the redesign of the booking app, used by 40,000 people a month','Built the shared component library with two engineers','Coached three junior designers']); job('2018 to 2022','Designer','Studio Falter, Bern',['Websites and apps for museums and city offices','Ran 60 user interviews'])
sec('Education'); job('2015 to 2018','BA Interaction Design','ZHdK',['Thesis on maps for people with low vision'])
sec('Skills'); p=d.add_paragraph('Languages:\tGerman (native), English (C1), French (B2)'); p.paragraph_format.tab_stops.add_tab_stop(Cm(3.5)); p=d.add_paragraph('Tools:\tFigma, Swift, HTML and CSS'); p.paragraph_format.tab_stops.add_tab_stop(Cm(3.5)); d.save(f'{out}/02-cv.docx')

# 3 letter
d=Document(); a4(d,2.5,2,2,2); d.styles['Normal'].font.name='Arial'; d.styles['Normal'].font.size=Pt(11); d.styles['Normal'].paragraph_format.space_after=Pt(0)
d.add_paragraph('Peter Ammann\nLindenweg 4\n3007 Bern'); [d.add_paragraph() for _ in range(3)]
p=d.add_paragraph('Hausverwaltung Sonnhalde AG\nPostfach\n3001 Bern'); p.paragraph_format.left_indent=Cm(9); [d.add_paragraph() for _ in range(3)]
p=d.add_paragraph('Bern, 3. November 2026'); p.paragraph_format.left_indent=Cm(9); [d.add_paragraph() for _ in range(2)]
d.add_paragraph().add_run('Kündigung der Wohnung, Lindenweg 4, 2. Stock links').bold=True; d.add_paragraph(); d.add_paragraph('Sehr geehrte Damen und Herren'); d.add_paragraph()
for x in('Hiermit kündige ich die oben genannte Wohnung fristgerecht auf den 31. März 2027. Bitte bestätigen Sie mir den Eingang dieser Kündigung schriftlich.','Für die Übergabe schlage ich den 30. März vor. Ich bin tagsüber unter der Nummer 031 555 02 46 erreichbar.'): q=d.add_paragraph(x); q.paragraph_format.space_after=Pt(10); q.paragraph_format.line_spacing=1.15
d.add_paragraph('Freundliche Grüsse'); [d.add_paragraph() for _ in range(3)]; d.add_paragraph('Peter Ammann'); d.save(f'{out}/03-letter.docx')

# 4 invoice
d=Document(); s=a4(d,2,2,2,2); d.styles['Normal'].font.name='Helvetica Neue'; d.styles['Normal'].font.size=Pt(10); p=s.footer.paragraphs[0]; p.text='Werkstatt Huber GmbH\tCHE-123.456.789 MWST\tIBAN CH00 0000 0000 0000 0000 0'
r=d.add_paragraph().add_run('Invoice 2026-118'); r.bold=True; r.font.size=Pt(22); d.add_paragraph('Date: 2 December 2026\nDue: 1 January 2027')
t=d.add_table(rows=1,cols=5); t.style='Table Grid'; t.alignment=WD_TABLE_ALIGNMENT.CENTER; W=[1,7.5,2,3,3.5]
for c,x in zip(t.rows[0].cells,('#','Description','Qty','Unit price','Amount')): c.text=''; r=c.paragraphs[0].add_run(x); r.bold=True; r.font.color.rgb=RGBColor(255,255,255); shade(c,'2B4C3F')
for i,(x,q,u) in enumerate((('Oak shelf, oiled, 180 × 30 cm',2,240),('Wall mounting',2,60),('Delivery within Zürich',1,85),('Repair of one drawer, new runner and handle, including the matching stain on the front',1,130)),1):
    for k,(c,y) in enumerate(zip(t.add_row().cells,(i,x,q,f'{u:.2f}',f'{q*u:.2f}'))): c.text=str(y); c.paragraphs[0].alignment=A.RIGHT if k>1 else A.LEFT
for x,y in(('Subtotal','815.00'),('VAT 8.1%','66.02'),('Total CHF','881.02')):
    c=t.add_row().cells; m=c[0].merge(c[3]); m.text=''; q=m.paragraphs[0]; q.alignment=A.RIGHT; q.add_run(x).bold=x[0]=='T'; c[4].text=''; q=c[4].paragraphs[0]; q.alignment=A.RIGHT; q.add_run(y).bold=x[0]=='T'
for row in t.rows:
    for c,w in zip(row.cells,W): c.width=Cm(w)
d.add_paragraph(); d.add_paragraph('Payable within 30 days without deduction. Thank you for your order.'); d.save(f'{out}/04-invoice.docx')

# 5 landscape section
d=Document(); s=a4(d); s.header.paragraphs[0].text='Timetable planning 2027'; d.add_heading('Room plan',0); [d.add_paragraph(x) for x in LOREM[:2]]
s=d.add_section(WD_SECTION.NEW_PAGE); s.orientation=WD_ORIENT.LANDSCAPE; s.page_width,s.page_height=Cm(29.7),Cm(21); d.add_heading('Week plan',1); t=d.add_table(rows=1,cols=8,style='Medium Shading 1 Accent 1')
for c,x in zip(t.rows[0].cells,('Time','Room 101','Room 102','Room 103','Lab A','Lab B','Gym','Library')): c.text=x
for i in range(26):
    for k,c in enumerate(t.add_row().cells): c.text=f'{8+i//4:02}:{i%4*15:02}' if k==0 else ('Maths 3b','','German 2a','Physics','Free','Sport 1c','Reading')[(i+k)%7]
t.rows[0]._tr.get_or_add_trPr().append(parse_xml(f'<w:tblHeader {nsdecls("w")}/>'))
s=d.add_section(WD_SECTION.NEW_PAGE); s.orientation=WD_ORIENT.PORTRAIT; s.page_width,s.page_height=Cm(21),Cm(29.7); d.add_heading('Remarks',1); d.add_paragraph(LOREM[3]); d.save(f'{out}/05-landscape.docx')

# 6 lab report
d=Document(); s=a4(d); d.styles['Normal'].font.name='Cambria'; d.add_heading('Lab report: density of a salt solution',0); p=d.add_paragraph('The density '); p.add_run('ρ').italic=True; p.add_run(' of the NaCl'); p.add_run(' solution was measured at 20 °C. Water is H'); r=p.add_run('2'); r.font.subscript=True; p.add_run('O, one litre is 10'); r=p.add_run('3'); r.font.superscript=True; p.add_run(' cm³.')
M='xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math"'
d.add_paragraph()._p.append(parse_xml(f'<m:oMathPara {M}><m:oMath><m:r><m:t>ρ=</m:t></m:r><m:f><m:num><m:r><m:t>m</m:t></m:r></m:num><m:den><m:r><m:t>V</m:t></m:r></m:den></m:f><m:r><m:t>=</m:t></m:r><m:rad><m:radPr><m:degHide m:val="1"/></m:radPr><m:deg/><m:e><m:sSup><m:e><m:r><m:t>a</m:t></m:r></m:e><m:sup><m:r><m:t>2</m:t></m:r></m:sup></m:sSup><m:r><m:t>+b</m:t></m:r></m:e></m:rad></m:oMath></m:oMathPara>'))
for t,l in(('Prepare the solutions','List Number'),('Weigh 5 g of salt','List Number 2'),('Fill up to 100 ml','List Number 2'),('Measure the mass','List Number'),('Repeat three times','List Number'),('Keep the bottle closed','List Bullet'),('Dry the pipette','List Bullet 2')): d.add_paragraph(t,style=l)
t=d.add_table(rows=3,cols=4,style='Table Grid'); t.cell(0,0).merge(t.cell(1,0)).text='Sample'; t.cell(0,1).merge(t.cell(0,3)).text='Density in g/cm³'; [setattr(t.cell(1,k),'text',f'Run {k}') for k in(1,2,3)]; [setattr(t.cell(2,k),'text',x) for k,x in enumerate(('5 %','1.034','1.035','1.033'))]
for x in(('10 %','1.071','1.070','1.072'),('15 %','1.109','1.108','1.109')):
    for c,y in zip(t.add_row().cells,x): c.text=y
d.add_paragraph('Table 1: Results',style='Caption'); d.add_picture(photo(900),width=Cm(9)); d.add_paragraph(LOREM[2]); d.save(f'{out}/06-lab-report.docx')

# 7 newsletter in two columns
d=Document(); a4(d,2,2,2,2); d.styles['Normal'].font.name='Georgia'; d.styles['Normal'].font.size=Pt(10.5); p=d.add_paragraph(); p.alignment=A.CENTER; r=p.add_run('The Harbour Letter'); r.font.size=Pt(34); r.bold=True; p=d.add_paragraph('Issue 12, autumn 2026'); p.alignment=A.CENTER
s=d.add_section(WD_SECTION.CONTINUOUS); s._sectPr.append(parse_xml(f'<w:cols {nsdecls("w")} w:num="2" w:space="500"/>')) if s._sectPr.find(qn('w:cols')) is None else (s._sectPr.find(qn('w:cols')).set(qn('w:num'),'2'),s._sectPr.find(qn('w:cols')).set(qn('w:space'),'500'))
d.add_heading('A new landing stage',2); d.add_picture(photo(900,(0.2,0.7)),width=Cm(8)); [d.add_paragraph(x) for x in LOREM]; d.add_heading('From the workshop',2); [d.add_paragraph(x) for x in LOREM[::-1]]; d.save(f'{out}/07-newsletter.docx')

# 8 contract, long
d=Document(); s=a4(d); d.styles['Normal'].font.name='Arial'; d.styles['Normal'].font.size=Pt(10); s.header.paragraphs[0].text='Draft 3, confidential'; s.header.paragraphs[0].alignment=A.RIGHT; p=s.footer.paragraphs[0]; p.alignment=A.RIGHT; field(p,' PAGE '); p.add_run(' / '); field(p,' NUMPAGES ','5')
num=d.part.numbering_part.element; ab=parse_xml(f'<w:abstractNum {nsdecls("w")} w:abstractNumId="77"><w:multiLevelType w:val="multilevel"/><w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="decimal"/><w:lvlText w:val="%1."/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="567" w:hanging="567"/></w:pPr><w:rPr><w:b/></w:rPr></w:lvl><w:lvl w:ilvl="1"><w:start w:val="1"/><w:numFmt w:val="decimal"/><w:lvlText w:val="%1.%2"/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="567" w:hanging="567"/></w:pPr></w:lvl><w:lvl w:ilvl="2"><w:start w:val="1"/><w:numFmt w:val="lowerLetter"/><w:lvlText w:val="(%3)"/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="1134" w:hanging="567"/></w:pPr></w:lvl></w:abstractNum>')
num.insert(0,ab); num.append(parse_xml(f'<w:num {nsdecls("w")} w:numId="77"><w:abstractNumId w:val="77"/></w:num>'))
def n(t,l,b=False):
    p=d.add_paragraph(); p._p.get_or_add_pPr().append(parse_xml(f'<w:numPr {nsdecls("w")}><w:ilvl w:val="{l}"/><w:numId w:val="77"/></w:numPr>')); r=p.add_run(t); r.bold=b; p.paragraph_format.keep_with_next=b; return p
d.add_heading('Rental agreement for a workshop',0)
for h in('Parties','Object','Term','Rent','Deposit','Use','Maintenance','Liability','Termination','Final provisions'):
    n(h,0,True); n(LOREM[len(h)%4],1); n(LOREM[(len(h)+1)%4],1); n('the tenant informs the landlord in writing,',2); n('the landlord answers within ten working days.',2)
d.add_paragraph(); p=d.add_paragraph('Place, date\t\tSignature'); d.add_paragraph('_______________________\t\t_______________________'); d.save(f'{out}/08-contract.docx')

# 9 US Letter flyer: floating picture, text box
d=Document(); s=d.sections[0]; s.page_width,s.page_height=Emu(7772400),Emu(10058400); d.add_heading('Open day at the harbour',0); p=d.add_paragraph(); r=p.add_run(); r.add_picture(photo(900),width=Cm(7)); inl=r._r.find('.//'+qn('wp:inline'))
kids=list(inl); an=parse_xml(f'<wp:anchor {nsdecls("wp","a","pic","r")} distT="0" distB="0" distL="114300" distR="114300" simplePos="0" relativeHeight="2" behindDoc="0" locked="0" layoutInCell="1" allowOverlap="1"><wp:simplePos x="0" y="0"/><wp:positionH relativeFrom="margin"><wp:align>right</wp:align></wp:positionH><wp:positionV relativeFrom="paragraph"><wp:posOffset>0</wp:posOffset></wp:positionV></wp:anchor>')
for k in kids:
    an.append(k)
    if k.tag==qn('wp:extent'): an.append(parse_xml(f'<wp:effectExtent {nsdecls("wp")} l="0" t="0" r="0" b="0"/>')); an.append(parse_xml(f'<wp:wrapSquare {nsdecls("wp")} wrapText="bothSides"/>'))
inl.getparent().replace(inl,an); p.add_run(LOREM[0]+' '+LOREM[1]+' '+LOREM[2]); d.add_paragraph(LOREM[3])
d.add_paragraph()._p.append(parse_xml(f'<w:r {nsdecls("w","wp","a")} xmlns:wps="http://schemas.microsoft.com/office/word/2010/wordprocessingShape"><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="4572000" cy="914400"/><wp:docPr id="9" name="Box"/><a:graphic><a:graphicData uri="http://schemas.microsoft.com/office/word/2010/wordprocessingShape"><wps:wsp><wps:cNvSpPr txBox="1"/><wps:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="4572000" cy="914400"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:solidFill><a:srgbClr val="FFF2CC"/></a:solidFill><a:ln w="12700"><a:solidFill><a:srgbClr val="BF9000"/></a:solidFill></a:ln></wps:spPr><wps:txbx><w:txbxContent><w:p><w:r><w:rPr><w:b/><w:sz w:val="28"/></w:rPr><w:t>Saturday, 12 June, from 10 am</w:t></w:r></w:p><w:p><w:r><w:t>Free entry. Bring a friend.</w:t></w:r></w:p></w:txbxContent></wps:txbx><wps:bodyPr/></wps:wsp></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>')); d.save(f'{out}/09-flyer-letter.docx')

# 10 notes: links, marks, changes, scripts
d=Document(); a4(d); d.add_heading('Meeting notes',1); p=d.add_paragraph('Link: '); link(p,'https://example.com','example.com'); p=d.add_paragraph(); r=p.add_run('Important'); r.font.highlight_color=H.YELLOW; p.add_run(', '); r=p.add_run('dropped'); r.font.strike=True; p.add_run(', '); r=p.add_run('underlined'); r.underline=True; p.add_run(', '); r=p.add_run('Small Caps'); r.font.small_caps=True; p.add_run(', ALL, '); r=p.add_run('all caps'); r.font.all_caps=True
p=d.add_paragraph('Kept '); p._p.append(parse_xml(f'<w:ins {nsdecls("w")} w:id="1" w:author="A" w:date="2026-01-01T00:00:00Z"><w:r><w:t xml:space="preserve">added words </w:t></w:r></w:ins>')); p._p.append(parse_xml(f'<w:del {nsdecls("w")} w:id="2" w:author="A" w:date="2026-01-01T00:00:00Z"><w:r><w:delText>deleted words</w:delText></w:r></w:del>')); p.add_run('end.')
for x in('☐ Book the room','☑ Send the invitation'): d.add_paragraph(x)
d.add_paragraph('Grüezi, ça va? 你好，世界。 こんにちは 🎉'); p=d.add_paragraph(); p._p.get_or_add_pPr().append(OxmlElement('w:bidi')); r=p.add_run('مرحبا بالعالم 123'); 
t=d.add_table(rows=2,cols=2,style='Table Grid'); t.cell(0,0).text='Outer'; q=t.cell(1,1).add_table(2,2); q.style='Table Grid'; q.cell(0,0).text='in'; q.cell(1,1).text='ner'
p=d.add_paragraph('Shaded paragraph with a box around it.'); p._p.get_or_add_pPr().append(parse_xml(f'<w:pBdr {nsdecls("w")}>'+''.join(f'<w:{e} w:val="single" w:sz="6" w:space="4" w:color="888888"/>' for e in('top','left','bottom','right'))+'</w:pBdr>')); p._p.get_or_add_pPr().append(parse_xml(f'<w:shd {nsdecls("w")} w:val="clear" w:fill="EEF3FA"/>'))
p=d.add_paragraph('Line one'); p.add_run().add_break(); p.add_run('line two after a soft break'); p.add_run().add_break(WD_BREAK.PAGE); p.add_run('After a page break inside a paragraph.'); d.save(f'{out}/10-notes.docx')

# 11 long table with a heading row, footnotes inside and around it
d=Document(); s=a4(d); s.footer.paragraphs[0].text='Members'; d.add_heading('Members',1); p=d.add_paragraph(LOREM[0]); note(p,1); t=d.add_table(rows=1,cols=3,style='Light Grid Accent 1')
for c,x in zip(t.rows[0].cells,('No.','Name','Place')): c.text=x
t.rows[0]._tr.get_or_add_trPr().append(parse_xml(f'<w:tblHeader {nsdecls("w")}/>'))
for i in range(95):
    r=t.add_row().cells; r[0].text=str(i+1); r[1].text='Member '+str(i+1); r[2].text=('Bern','Zürich','Basel')[i%3]
    if i==30: note(r[1].paragraphs[0],2)
for x in LOREM*3: d.add_paragraph(x)
note(d.paragraphs[-1],3); f=f'{out}/11-long-table.docx'; d.save(f); footnotes(f,['The list is kept by the office.','Honorary member since 2004, proposed by the assembly and confirmed in writing the year after. The papers are in the archive, second shelf, together with the older lists.','Checked in May.'])
