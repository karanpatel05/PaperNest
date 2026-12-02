import Foundation

/// The page a browser shows for a Wi-Fi transfer: the code, then files to
/// send and the library to take from. A link scanned from the device's QR
/// code carries the code after "#": the script takes it out of the address
/// bar and sends it to `/login` once, as if typed, so a phone that scanned
/// goes straight on and one with an old code is asked to type. Its words are the app's own,
/// in the device's language, handed to the script as JSON data (not script).
/// Every name from the library is set as text, never as HTML, so a document
/// called `<img onerror=…>` is only ever a name. The script and style are
/// files of their own, so the page's policy allows no inline script at all.
enum TransferPage {
    static func html() -> Data {
        let words: [String: String] = [
            "title": L10n.wifiWebTitle, "enterCode": L10n.wifiWebEnterCode, "codeLabel": L10n.wifiWebCodeLabel,
            "connect": L10n.wifiWebConnect, "wrong": L10n.wifiWebWrong, "locked": L10n.wifiWebLocked,
            "upload": L10n.wifiWebUpload, "choose": L10n.wifiWebChoose, "drop": L10n.wifiWebDrop,
            "sending": L10n.wifiWebSending, "added": L10n.wifiWebAdded, "failed": L10n.wifiWebFailed,
            "library": L10n.wifiWebLibrary, "download": L10n.wifiWebDownload, "empty": L10n.wifiWebEmpty,
            "notice": L10n.wifiWebNotice, "ended": L10n.wifiWebEnded, "document": L10n.wifiWebDocument,
            "file": L10n.wifiWebFile, "stale": L10n.wifiWebStale,
        ]
        let json = (try? JSONSerialization.data(withJSONObject: words, options: [.sortedKeys]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        // Inside a <script type="application/json"> block, "</" could close it.
        let data = json.replacingOccurrences(of: "<", with: "\\u003c")
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        return Data("""
        <!doctype html>
        <html lang="\(escape(language))"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escape(L10n.wifiWebTitle))</title>
        <link rel="stylesheet" href="/app.css">
        <script type="application/json" id="words">\(data)</script>
        <script src="/app.js" defer></script>
        </head><body>
        <main>
          <h1 id="heading"></h1>
          <p class="notice" id="notice"></p>
          <section id="signin">
            <p id="enter"></p>
            <form id="codeform">
              <label for="code" id="codelabel"></label>
              <input id="code" name="code" inputmode="numeric" autocomplete="one-time-code" maxlength="7" required>
              <button type="submit" id="connect"></button>
            </form>
            <p class="message" id="signinmessage" role="alert"></p>
          </section>
          <section id="transfer" hidden>
            <h2 id="uploadheading"></h2>
            <div id="dropzone">
              <label class="button" for="files" id="choose"></label>
              <input type="file" id="files" multiple>
              <p id="drop"></p>
            </div>
            <ul id="uploads"></ul>
            <h2 id="libraryheading"></h2>
            <ul id="items"></ul>
          </section>
          <p class="message" id="ended" hidden></p>
        </main>
        </body></html>
        """.utf8)
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Names only ever go in with `textContent`; `innerHTML` is never used.
    static let script = #"""
    "use strict";
    const words = JSON.parse(document.getElementById("words").textContent);
    const $ = (id) => document.getElementById(id);
    const say = (id, text) => { $(id).textContent = text; };

    function setWords() {
      say("heading", words.title); say("notice", words.notice); say("enter", words.enterCode);
      say("codelabel", words.codeLabel); say("connect", words.connect); say("uploadheading", words.upload);
      say("choose", words.choose); say("drop", words.drop); say("libraryheading", words.library);
    }

    function ended() {
      $("signin").hidden = true; $("transfer").hidden = true;
      $("ended").hidden = false; say("ended", words.ended);
    }

    function signedOut() { $("transfer").hidden = true; $("signin").hidden = false; }

    // Sends a code, typed or scanned; `refused` is what to say when it is wrong.
    async function enter(code, refused) {
      say("signinmessage", "");
      let answer;
      try {
        answer = await fetch("/login", { method: "POST", body: code, credentials: "same-origin" });
      } catch (error) { return ended(); }
      if (answer.ok) { $("code").value = ""; return showTransfer(); }
      say("signinmessage", answer.status === 429 ? words.locked : refused);
    }

    function signIn(event) {
      event.preventDefault();
      enter($("code").value, words.wrong);
    }

    // The code a scanned link carries after "#", taken out of the address
    // bar and the history so it is not kept or shared with the address.
    function scannedCode() {
      const code = location.hash.slice(1);
      if (!/^[0-9]{1,12}$/.test(code)) return "";
      history.replaceState(null, "", location.pathname);
      return code;
    }

    function size(bytes) {
      if (bytes < 1024) return bytes + " B";
      const units = ["KB", "MB", "GB"];
      let value = bytes / 1024, unit = 0;
      while (value >= 1024 && unit < units.length - 1) { value /= 1024; unit += 1; }
      return value.toFixed(value < 10 ? 1 : 0) + " " + units[unit];
    }

    async function listItems() {
      let answer;
      try { answer = await fetch("/items", { credentials: "same-origin" }); } catch (error) { return ended(); }
      if (answer.status === 401) return signedOut();
      if (!answer.ok) return;
      const items = await answer.json();
      const list = $("items");
      list.replaceChildren();
      if (items.length === 0) {
        const empty = document.createElement("li");
        empty.className = "empty"; empty.textContent = words.empty;
        list.append(empty);
        return;
      }
      for (const item of items) {
        const row = document.createElement("li");
        const name = document.createElement("span");
        name.className = "name"; name.textContent = item.name;
        const detail = document.createElement("span");
        detail.className = "detail";
        detail.textContent = item.kind === "file" ? words.file + " · " + size(item.size) : words.document;
        const link = document.createElement("a");
        link.href = "/download/" + encodeURIComponent(item.id);
        link.textContent = words.download;
        link.setAttribute("download", "");
        row.append(name, detail, link);
        list.append(row);
      }
    }

    function send(file) {
      const row = document.createElement("li");
      const name = document.createElement("span");
      name.className = "name"; name.textContent = file.name;
      const state = document.createElement("span");
      state.className = "detail"; state.textContent = words.sending;
      const bar = document.createElement("progress");
      bar.max = 1; bar.value = 0;
      row.append(name, state, bar);
      $("uploads").append(row);
      return new Promise((done) => {
        const request = new XMLHttpRequest();
        request.open("POST", "/upload?name=" + encodeURIComponent(file.name));
        request.upload.onprogress = (event) => { if (event.lengthComputable) bar.value = event.loaded / event.total; };
        request.onload = () => {
          if (request.status === 401) { signedOut(); return done(false); }
          const added = request.status === 200;
          state.textContent = added ? words.added : words.failed;
          bar.value = 1; bar.hidden = true;
          done(added);
        };
        request.onerror = () => { state.textContent = words.failed; done(false); };
        request.send(file);
      });
    }

    async function sendAll(files) {
      for (const file of files) { await send(file); }
      listItems();
    }

    function showTransfer() {
      $("signin").hidden = true; $("transfer").hidden = false;
      listItems();
    }

    document.addEventListener("DOMContentLoaded", () => {
      setWords();
      $("codeform").addEventListener("submit", signIn);
      $("files").addEventListener("change", (event) => { sendAll(Array.from(event.target.files)); event.target.value = ""; });
      const zone = $("dropzone");
      zone.addEventListener("dragover", (event) => { event.preventDefault(); zone.classList.add("over"); });
      zone.addEventListener("dragleave", () => zone.classList.remove("over"));
      zone.addEventListener("drop", (event) => {
        event.preventDefault(); zone.classList.remove("over");
        sendAll(Array.from(event.dataTransfer.files));
      });
      // Already signed in (a reload): go straight on. Otherwise a scanned
      // link's code is sent once; a wrong one leaves the form to type in.
      const scanned = scannedCode();
      fetch("/items", { credentials: "same-origin" }).then((answer) => {
        if (answer.ok) return showTransfer();
        if (scanned) return enter(scanned, words.stale);
      }).catch(() => {});
    });
    """#

    static let style = #"""
    :root { color-scheme: light dark; --accent: #7545F8; --text: #17172B; --muted: #62636E; --surface: #FFFFFF;
            --background: #F7F7F5; --line: #E6E6E3; }
    @media (prefers-color-scheme: dark) {
      :root { --accent: #C5AEFF; --text: #F6F2FF; --muted: #A1A1A6; --surface: #1C1C1F; --background: #141415; --line: #2E2E33; }
    }
    * { box-sizing: border-box; }
    body { margin: 0; font: 16px/1.5 -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
           background: var(--background); color: var(--text); }
    main { max-width: 680px; margin: 0 auto; padding: 32px 20px; }
    h1 { font-size: 26px; margin: 0 0 4px; }
    h2 { font-size: 18px; margin: 28px 0 10px; }
    .notice { color: var(--muted); font-size: 14px; margin: 0 0 24px; }
    form { display: flex; gap: 10px; align-items: center; flex-wrap: wrap; }
    input#code { font: 600 22px ui-monospace, Menlo, monospace; letter-spacing: 4px; width: 9em; padding: 8px 12px;
                 border: 1px solid var(--line); border-radius: 10px; background: var(--surface); color: var(--text); }
    button, .button { font: 600 16px inherit; padding: 10px 18px; border: 0; border-radius: 10px;
                      background: var(--accent); color: var(--surface); cursor: pointer; display: inline-block; }
    .message { color: #C81E1E; min-height: 1.5em; }
    #dropzone { border: 2px dashed var(--line); border-radius: 14px; padding: 24px; text-align: center; background: var(--surface); }
    #dropzone.over { border-color: var(--accent); }
    #dropzone p { color: var(--muted); margin: 10px 0 0; }
    input#files { position: absolute; width: 1px; height: 1px; opacity: 0; }
    ul { list-style: none; padding: 0; margin: 0; }
    li { display: flex; gap: 12px; align-items: center; padding: 10px 14px; background: var(--surface);
         border: 1px solid var(--line); border-radius: 10px; margin-bottom: 8px; }
    li .name { font-weight: 600; flex: 1; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
    li .detail { color: var(--muted); font-size: 14px; }
    li a { color: var(--accent); font-weight: 600; text-decoration: none; }
    li.empty { color: var(--muted); justify-content: center; }
    progress { width: 120px; }
    """#
}
