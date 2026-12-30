#!/usr/bin/env python3
"""Optional native acceptance test. Requires Thunderbird with Marionette.

Run from any directory: python3 t/thunderbird-integration.py
All source data, export, logs and the disposable profile are created in /tmp.
The real user profile is never opened. No third-party Python packages needed.
"""
import base64
import email
import email.policy
import json
import os
from pathlib import Path
import shutil
import socket
import struct
import subprocess
import tempfile
import time

REPO = Path(__file__).resolve().parent.parent
ROOT = Path(tempfile.mkdtemp(prefix="mh2mail-thunderbird-", dir="/tmp"))
PROFILE = ROOT / "profile"
LOCAL = PROFILE / "Mail" / "Local Folders"
LOCAL.mkdir(parents=True)
SOURCE = ROOT / "MH"
SOURCE.mkdir()
(SOURCE / "nested").mkdir()
(SOURCE / "caf\u00e9").mkdir()
BODY = b"From danger\n>From quoted\nlast\n"
ATTACHMENT = bytes(range(256))
DATE = b"Date: Tue, 14 Nov 2023 22:13:20 +0000\nReceived: from host id abc; Tue, 14 Nov 2023 22:13:20 +0000\n"
(SOURCE / "1").write_bytes(DATE + b"From: sender@example.test\nTo: receiver@example.test\nSubject: original\nMessage-ID: <one@example.test>\n\n" + BODY)
(SOURCE / "2").write_bytes(DATE + b"Subject: recovered\nMessage-ID: <two@example.test>\n\ndeleted but kept\n")
(SOURCE / "3").write_bytes(DATE + b'Message-ID: <mime@example.test>\nSubject: MIME\nMIME-Version: 1.0\nContent-Type: multipart/mixed; boundary="test-boundary"\n\n--test-boundary\nContent-Type: text/plain\n\nAttachment test\n--test-boundary\nContent-Type: application/octet-stream\nContent-Disposition: attachment; filename="test.bin"\nContent-Transfer-Encoding: base64\n\n' + base64.encodebytes(ATTACHMENT) + b'--test-boundary--\n')
(SOURCE / "nested" / "1").write_bytes(b"Subject: nested mac\rMessage-ID: <nested@example.test>\r\rFrom mac\r")
(SOURCE / "caf\u00e9" / "1").write_bytes(b"Subject: unicode folder\r\nMessage-ID: <unicode@example.test>\r\n\r\nbody\r\n")
(SOURCE / ".claws_mark").write_bytes(struct.pack("<IIIIIII", 2, 1, 4 | 16 | 32 | 8192, 2, 8, 3, 2))
subprocess.run(["perl", str(REPO / "mh2mail"), "--mode=claws", str(SOURCE), str(ROOT / "export")], check=True, capture_output=True)
shutil.copytree(ROOT / "export" / "mailboxes", LOCAL, dirs_exist_ok=True)
# Force real compaction rather than an empty no-op, only in the profile copy.
with (LOCAL / "MH Root").open("ab") as output:
    output.write(b"From - Tue Nov 14 22:13:20 2023\nX-Mozilla-Status: 0009\nX-Mozilla-Status2: 00000000\nSubject: expunged sentinel\nMessage-ID: <sentinel@example.test>\n\nremove only this synthetic sentinel\n\n")
initial_size = (LOCAL / "MH Root").stat().st_size
with socket.socket() as reservation:
    reservation.bind(("127.0.0.1", 0))
    port = reservation.getsockname()[1]
prefs = {
    "marionette.port": port, "marionette.enabled": True,
    "mail.shell.checkDefaultClient": False, "mail.provider.enabled": False,
    "mail.accountmanager.accounts": "account1", "mail.accountmanager.defaultaccount": "account1",
    "mail.accountmanager.localfoldersserver": "server1", "mail.account.account1.server": "server1",
    "mail.server.server1.type": "none", "mail.server.server1.hostname": "Local Folders",
    "mail.server.server1.userName": "nobody", "mail.server.server1.name": "Local Folders",
    "mail.server.server1.directory": str(LOCAL),
    "mail.server.server1.storeContractID": "@mozilla.org/msgstore/berkeleystore;1",
    "mailnews.start_page.enabled": False, "datareporting.policy.dataSubmissionEnabled": False,
    "app.update.auto": False, "mailnews.database.global.indexer.enabled": False,
}
(PROFILE / "user.js").write_text("".join(f"user_pref({json.dumps(k)}, {json.dumps(v)});\n" for k, v in prefs.items()))
env = dict(os.environ, HOME=str(ROOT), MOZ_HEADLESS="1", MOZ_MARIONETTE="1")
log = (ROOT / "thunderbird.log").open("w")
process = subprocess.Popen(["thunderbird", "--headless", "--no-remote", "--profile", str(PROFILE), "--marionette", "--remote-allow-system-access"], env=env, stdout=log, stderr=log)
connection = None
sequence = 0

def receive():
    prefix = b""
    while not prefix.endswith(b":"):
        char = connection.recv(1)
        if not char:
            raise RuntimeError("Marionette disconnected")
        prefix += char
    remaining = int(prefix[:-1])
    data = b""
    while remaining:
        chunk = connection.recv(remaining)
        if not chunk:
            raise RuntimeError("Truncated Marionette response")
        data += chunk
        remaining -= len(chunk)
    return json.loads(data)

def command(name, arguments):
    global sequence
    sequence += 1
    packet = json.dumps([0, sequence, name, arguments]).encode()
    connection.sendall(str(len(packet)).encode() + b":" + packet)
    response = receive()
    if response[2]:
        raise RuntimeError(response[2])
    return response[3]

SCRIPT = r"""
const phase=arguments[0], done=arguments[arguments.length-1];
(async()=>{
 const {MailServices}=ChromeUtils.importESModule('resource:///modules/MailServices.sys.mjs');
 const root=MailServices.accounts.localFoldersServer.rootFolder;
 const result=[];
 const listener=(resolve,reject)=>({OnStartRunningUrl(){},OnStopRunningUrl(url,status){status?reject(status):resolve();}});
 async function walk(parent) {
  for(const folder of parent.subFolders) {
   if(['Trash','Unsent Messages'].includes(folder.name))continue;
   const local=folder.QueryInterface(Ci.nsIMsgLocalMailFolder);
   if(phase==='repair') {
    folder.ForceDBClosed();
    const summary=folder.filePath.clone();summary.leafName+='.msf';
    if(summary.exists())summary.remove(false);
   }
   await new Promise((resolve,reject)=>{
    try { const db=local.getDatabaseWithReparse(listener(resolve,reject),null);if(db)resolve(); }
    catch(e){if(e.result!==Cr.NS_ERROR_NOT_INITIALIZED)reject(String(e));}
   });
   if(phase==='compact')await new Promise((resolve,reject)=>folder.compact(listener(resolve,reject),null));
   const messages=[];
   for(const msg of folder.messages) {
    const input=folder.getMsgInputStream(msg);
    const stream=Cc['@mozilla.org/scriptableinputstream;1'].createInstance(Ci.nsIScriptableInputStream);
    stream.init(input);let raw='';while(stream.available())raw+=stream.read(Math.min(65536,stream.available()));stream.close();
    messages.push({id:msg.messageId,subject:msg.subject,flags:msg.flags,date:msg.dateInSeconds,
     received:msg.getUint32Property('dateReceived'),keywords:msg.getStringProperty('keywords'),
     junk:msg.getStringProperty('junkscore'),raw});
   }
   result.push({name:folder.name,uri:folder.URI,messages});
   await walk(folder);
  }
 }
 await walk(root);done(result);
})().catch(e=>done({error:String(e),stack:e.stack}));
"""

try:
    print(f"Disposable profile: {PROFILE}", flush=True)
    for _ in range(150):
        try:
            connection = socket.create_connection(("127.0.0.1", port), timeout=.5)
            break
        except OSError:
            if process.poll() is not None:
                raise RuntimeError((ROOT / "thunderbird.log").read_text())
            time.sleep(.2)
    else:
        raise RuntimeError("Marionette did not start")
    connection.settimeout(65)
    receive()
    session = command("WebDriver:NewSession", {"capabilities": {}})
    version = session["capabilities"]["browserVersion"]
    command("Marionette:SetContext", {"value": "chrome"})
    command("WebDriver:SetTimeouts", {"script": 60000})
    results = {}
    for phase in ("initial", "repair", "compact", "repair"):
        folders = command("WebDriver:ExecuteAsyncScript", {"script": SCRIPT, "args": [phase], "newSandbox": False})["value"]
        if isinstance(folders, dict):
            raise RuntimeError(folders)
        messages = {m["id"]: m for f in folders for m in f["messages"]}
        assert set(messages) == {"one@example.test", "two@example.test", "mime@example.test", "nested@example.test", "unicode@example.test"}, messages.keys()
        one = messages["one@example.test"]
        assert one["flags"] & 0x100F == 0x1007, one
        assert one["date"] == one["received"] == 1700000000, one
        assert set(one["keywords"].split()) == {"$Junk", "mh2mail-junk"}, one
        assert one["junk"] == "", "Native junk behavior changed; revisit documentation"
        raw = one["raw"].replace("\r\n", "\n")
        assert raw.split("\n\n", 1)[1] == BODY.decode(), repr(raw)
        mime = email.message_from_bytes(messages["mime@example.test"]["raw"].encode("latin1"), policy=email.policy.default)
        attachment = list(mime.iter_attachments())[0]
        assert attachment.get_payload(decode=True) == ATTACHMENT
        assert messages["mime@example.test"]["flags"] & 1 == 0, 'unread state lost'
        assert messages["two@example.test"]["flags"] & 8 == 0, 'recovered message expunged'
        assert any('Recovered%20Deleted/' in f["uri"] and any(m["id"] == 'two@example.test' for m in f["messages"]) for f in folders)
        assert any('caf\u00e9' in f["name"] for f in folders), 'Unicode folder missing'
        key = phase if phase not in results else "repair_after_compaction"
        results[key] = folders
        print(f"PASS: {phase}: folders, counts, bodies, MIME attachment, dates, flags and junk tags", flush=True)
    assert (LOCAL / "MH Root").stat().st_size < initial_size, 'compaction did not reclaim sentinel'
    (ROOT / "results.json").write_text(json.dumps({"version": version, "phases": results}, indent=2))
    command("WebDriver:DeleteSession", {})
    print(f"Thunderbird {version}: all native acceptance checks passed. Results: {ROOT / 'results.json'}", flush=True)
finally:
    if connection:
        connection.close()
    process.terminate()
    try:
        process.wait(timeout=15)
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait()
    log.close()
