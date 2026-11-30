"""Read translated workbooks into a data-only Lua table (stdlib only)."""
import base64
import io
import posixpath
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
import zipfile

NS = {'s': 'http://schemas.openxmlformats.org/spreadsheetml/2006/main'}

def read_workbook(path):
    with zipfile.ZipFile(path) as z:
        strings = []
        if 'xl/sharedStrings.xml' in z.namelist():
            strings = [''.join(n.itertext()) for n in ET.fromstring(z.read('xl/sharedStrings.xml'))]
        rels = {r.attrib['Id']: posixpath.normpath('xl/' + r.attrib['Target']) if not r.attrib['Target'].startswith('/') else r.attrib['Target'].lstrip('/') for r in ET.fromstring(z.read('xl/_rels/workbook.xml.rels'))}
        sheets = {}
        for sheet in ET.fromstring(z.read('xl/workbook.xml')).find('s:sheets', NS):
            rid = sheet.attrib['{http://schemas.openxmlformats.org/officeDocument/2006/relationships}id']
            rows = []
            for row in ET.fromstring(z.read(rels[rid])).findall('s:sheetData/s:row', NS):
                values = {}
                for c in row:
                    col = re.match('[A-Z]+', c.attrib['r'])[0]
                    if c.find('s:f', NS) is not None:
                        raise ValueError('请将公式粘贴为纯文本后导入')
                    value = c.findtext('s:v', '', NS)
                    if c.attrib.get('t') == 's': value = strings[int(value)]
                    if c.attrib.get('t') == 'inlineStr': value = ''.join(c.find('s:is', NS).itertext())
                    values[col] = value
                rows.append(values)
            sheets[sheet.attrib['name']] = rows
    main, check = sheets['字幕'], sheets['校验信息']
    assert [main[0].get(c) for c in 'ABCD'] == ['ID', '轨道', '入点', '出点'], '字幕表头不匹配'
    languages = [(c, v) for c, v in main[0].items() if c not in 'ABCD' and v.strip()]
    assert languages and len({v for c,v in languages}) == len(languages), '语言表头为空或重复'
    metadata = {r.get('A'): r.get('B') for r in check[1:] if not r.get('A','').startswith('SUB-')}
    checks = {r['A']: r for r in check[1:] if r.get('A','').startswith('SUB-')}
    rows = []
    seen = set()
    for r in main[1:]:
        if not any(r.values()): continue
        ident = r.get('A')
        assert ident in checks and ident not in seen, '字幕 ID 缺失或重复'
        seen.add(ident)
        cr = checks[ident]
        assert r.get('B') == cr['C'], '字幕轨道与校验信息不同'
        rows.append([ident, int(cr['C'][1:]), int(cr['D']), int(cr['E']), *[r.get(c,'') for c,v in languages]])
    assert rows and seen == set(checks), '字幕行不完整'
    return {'languages': [v for c,v in languages], 'rows': rows, 'fps': int(metadata['帧率']), 'start': int(metadata['起始帧']), 'tc': metadata['起始时间码']}

def lua(value):
    if isinstance(value, str): return '"' + ''.join('\\%03d' % b for b in value.encode('utf-8')) + '"'
    if isinstance(value, int): return str(value)
    if isinstance(value, list): return '{' + ','.join(map(lua,value)) + '}'
    return '{' + ','.join('['+lua(k)+']='+lua(v) for k,v in value.items()) + '}'

def process(request, response_dir=None):
    response = (response_dir / request.with_suffix('.setting').name
                if response_dir is not None else request.with_suffix('.setting'))
    response.parent.mkdir(parents=True, exist_ok=True)
    try:
        token = request.stem.split('__', 2)[2]
        if token == 'pick':
            if sys.platform != 'darwin':
                raise ValueError('当前系统不支持 Mac 文件选择器')
            picker = request.parent.parent / 'mac_picker/SubtitleFilePicker.app/Contents/MacOS/SubtitleFilePicker'
            try:
                selected = subprocess.run([str(picker)], capture_output=True, timeout=300)
            except subprocess.TimeoutExpired:
                raise ValueError('选择文件超时，请重新运行字幕替换')
            if selected.returncode == 2:
                result = {'cancelled': 1}
            elif selected.returncode != 0:
                raise ValueError(selected.stderr.decode('utf-8', errors='replace').strip() or '无法打开文件选择器，请重新安装字幕工具')
            else:
                result = read_workbook(io.BytesIO(selected.stdout))
        else:
            path = base64.urlsafe_b64decode(token + '=' * (-len(token) % 4)).decode('utf-8')
            result = read_workbook(path)
    except Exception as error:
        result = {'error': str(error)}
    temporary = response.with_suffix('.tmp')
    temporary.write_text('return ' + lua(result), encoding='utf-8')
    temporary.replace(response)
    request.unlink()
