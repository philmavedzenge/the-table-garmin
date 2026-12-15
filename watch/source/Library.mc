import Toybox.Application;
import Toybox.Lang;
import Toybox.Media;

// Everything the app remembers, in Application.Storage.
// Storage values are capped at 8 KB, so each sermon gets its own key:
//   "queue"  Array of codes waiting to download
//   "lib"    Array of codes on the watch
//   "q:CODE" queued sermon  {"c","t","p","m","h"}
//   "s:CODE" downloaded sermon {"c","t","p","m","id","pos","done"}
//   "cur"    code of the sermon the player should start with
module Library {

    // The app's display name, from resources/strings (one place to rename).
    function appName() as String {
        return Application.loadResource(Rez.Strings.AppName) as String;
    }

    // Change this to where the catalog JSON is published (must end in "/").
    const CATALOG_URL = "https://philmavedzenge.github.io/the-table-garmin/";
    const AUDIO_HOST = "https://d21kl6o5a7faj0.cloudfront.net/repo/";

    // Storage keys (see the list at the top of this file).
    const KEY_QUEUE = "queue";
    const KEY_LIB = "lib";
    const KEY_CUR = "cur";
    function queuedKey(code as String) as String { return "q:" + code; }
    function sermonKey(code as String) as String { return "s:" + code; }

    function codes(key as String) as Array<String> {
        var v = Application.Storage.getValue(key);
        return v == null ? ([] as Array<String>) : v as Array<String>;
    }

    // Read a saved field safely: older or damaged records may lack it.
    function num(v as Object?, dflt as Number) as Number {
        return v instanceof Number ? v as Number : dflt;
    }
    function str(v as Object?) as String {
        return v instanceof String ? v as String : "";
    }

    function clip(t as String) as String {
        return t.length() > 120 ? t.substring(0, 120) as String : t;
    }

    // A sermon code like "47-0412" or "65-1127B" (as in codeFromTitle).
    function isValidCode(c) as Boolean {
        if (!(c instanceof String) || c.length() > 8 || codeFromTitle(c) == null) {
            return false;
        }
        if (c.length() == 7) {
            return true;
        }
        var last = (c.substring(7, 8) as String).toCharArray()[0];
        return last >= 'A' && last <= 'Z';
    }

    // A sermon's row text: "47-0412 Faith Is The Substance".
    function label(code as String, s as Dictionary) as String {
        return code + " " + str(s["t"]);
    }

    // The media file reference for a saved sermon, or null if it has none.
    function refFor(s as Dictionary?) as Media.ContentRef? {
        if (s == null || s["id"] == null) {
            return null;
        }
        return new Media.ContentRef(s["id"], Media.CONTENT_TYPE_AUDIO);
    }

    // Catalog group keys go into file names: allow 1 to 8 letters or digits
    // (or a number), so a damaged catalog can't change the path requested.
    function isSafeKey(k) as Boolean {
        if (k instanceof Number) {
            return (k as Number) >= 0;
        }
        if (!(k instanceof String) || k.length() < 1 || k.length() > 8) {
            return false;
        }
        var chars = k.toCharArray();
        for (var i = 0; i < chars.size(); i++) {
            var c = chars[i];
            if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'))) {
                return false;
            }
        }
        return true;
    }

    // The media file for ref, or null if it is gone (some firmware throws,
    // some returns null).
    function cachedObj(ref as Media.ContentRef) as Media.Content? {
        try {
            return Media.getCachedContentObj(ref);
        } catch (e) {
            return null;
        }
    }

    function queueCodes() as Array<String> { return codes(KEY_QUEUE); }
    function libCodes() as Array<String> { return codes(KEY_LIB); }

    function isQueued(code as String) as Boolean { return queueCodes().indexOf(code) >= 0; }
    function isOnWatch(code as String) as Boolean { return libCodes().indexOf(code) >= 0; }

    function getQueued(code as String) as Dictionary? {
        return Application.Storage.getValue(queuedKey(code)) as Dictionary?;
    }

    function getSermon(code as String) as Dictionary? {
        return Application.Storage.getValue(sermonKey(code)) as Dictionary?;
    }

    // Saves only the fields a download needs, with text cut to a sensible
    // length, so an odd catalog entry can't overflow storage.
    function enqueue(s as Dictionary) as Void {
        var code = s["c"] as String;
        var q = queueCodes();
        if (q.indexOf(code) < 0) {
            q.add(code);
            Application.Storage.setValue(queuedKey(code), {
                "c" => code, "t" => clip(str(s["t"])), "p" => clip(str(s["p"])),
                "m" => num(s["m"], 0), "h" => s["h"]
            });
            Application.Storage.setValue(KEY_QUEUE, q);
        }
    }

    function dequeue(code as String) as Void {
        var q = queueCodes();
        q.remove(code);
        Application.Storage.setValue(KEY_QUEUE, q);
        Application.Storage.deleteValue(queuedKey(code));
    }

    // Save a newly downloaded sermon's record (not yet played).
    function saveSermon(code as String, title as String, place as String, mins as Number, refId as Object) as Void {
        Application.Storage.setValue(sermonKey(code), {
            "c" => code, "t" => title, "p" => place, "m" => mins,
            "id" => refId, "pos" => 0, "done" => false
        });
    }

    // Called by the sync when a download finishes.
    function addDownloaded(s as Dictionary, refId as Object) as Void {
        var code = s["c"] as String;
        saveSermon(code, str(s["t"]), str(s["p"]), num(s["m"], 0), refId);
        var lib = libCodes();
        if (lib.indexOf(code) < 0) {
            lib.add(code);
            Application.Storage.setValue(KEY_LIB, sortNewestFirst(lib));
        }
        dequeue(code);
    }

    // Downloads are saved by a separate background task, and this part of
    // the app may not see its saved list until the watch reloads it. The
    // media storage itself is always current, so add any sermon found there
    // that the list is missing. Each file's title tag reads like
    // "47-0412 Faith Is The Substance VGR".
    function reconcile() as Void {
        var lib = libCodes();
        var known = {};
        var kept = [] as Array<String>;
        for (var i = 0; i < lib.size(); i++) {
            var s = getSermon(lib[i]);
            if (s == null || s["id"] == null) {
                continue;  // record lost or damaged: drop it so its file is found again below
            }
            kept.add(lib[i]);
            known[s["id"]] = true;
        }
        var changed = kept.size() < lib.size();
        lib = kept;
        // Null when no audio is stored yet (fresh install): nothing to add.
        var it = Media.getContentRefIter({:contentType => Media.CONTENT_TYPE_AUDIO});
        var ref = it == null ? null : it.next();
        while (ref != null) {
            var id = ref.getId();
            if (!known.hasKey(id)) {
                var title = null;
                var obj = cachedObj(ref);
                if (obj != null) {
                    title = obj.getMetadata().title;
                }
                var code = codeFromTitle(title);
                if (code != null && lib.indexOf(code) < 0) {
                    var q = getQueued(code);
                    saveSermon(code,
                        q != null ? str(q["t"]) : cleanTitle(title as String, code),
                        q != null ? str(q["p"]) : "",
                        q != null ? num(q["m"], 0) : 0,
                        id);
                    lib.add(code);
                    changed = true;
                    if (q != null) {
                        dequeue(code);
                    }
                }
            }
            ref = (it as Media.ContentIterator).next();
        }
        if (changed) {
            Application.Storage.setValue(KEY_LIB, sortNewestFirst(lib));
        }
    }

    // "47-0412 Faith Is The Substance VGR" -> "47-0412"; null if no code.
    function codeFromTitle(title) as String? {
        if (!(title instanceof String) || title.length() < 7) {
            return null;
        }
        var sp = title.find(" ");
        var code = sp == null ? title : title.substring(0, sp);
        var chars = code.toCharArray();
        if (chars.size() < 7 || chars[2] != '-') {
            return null;
        }
        for (var i = 0; i < 7; i++) {
            if (i != 2 && (chars[i] < '0' || chars[i] > '9')) {
                return null;
            }
        }
        return code;
    }

    // "47-0412 Faith Is The Substance VGR" -> "Faith Is The Substance"
    function cleanTitle(title as String, code as String) as String {
        var t = title.substring(code.length(), title.length());
        if (t.length() > 4 && t.substring(t.length() - 4, t.length()).equals(" VGR")) {
            t = t.substring(0, t.length() - 4);
        }
        while (t.length() > 0 && t.substring(0, 1).equals(" ")) {
            t = t.substring(1, t.length());
        }
        return t;
    }

    // Returns false, and keeps the sermon listed, if its file is still on
    // the watch afterwards: otherwise reconcile would list it again anyway.
    function deleteSermon(code as String) as Boolean {
        var ref = refFor(getSermon(code));
        if (ref != null) {
            try {
                Media.deleteCachedItem(ref);
            } catch (e) {
                // Already gone from the media cache; just forget it.
            }
            if (cachedObj(ref) != null) {
                return false;
            }
        }
        var lib = libCodes();
        lib.remove(code);
        Application.Storage.setValue(KEY_LIB, lib);
        Application.Storage.deleteValue(sermonKey(code));
        if (code.equals(Application.Storage.getValue(KEY_CUR))) {
            Application.Storage.deleteValue(KEY_CUR);
        }
        return true;
    }

    function codeForRefId(refId as Object) as String? {
        var lib = libCodes();
        for (var i = 0; i < lib.size(); i++) {
            var s = getSermon(lib[i]);
            if (s != null && refId.equals(s["id"])) {
                return lib[i];
            }
        }
        return null;
    }

    function savePosition(refId as Object, pos as Number, done as Boolean) as Void {
        var code = codeForRefId(refId);
        if (code != null) {
            setProgress(code, pos, done);
        }
    }

    function setStart(code as String, fromBeginning as Boolean) as Void {
        Application.Storage.setValue(KEY_CUR, code);
        if (fromBeginning) {
            setProgress(code, 0, false);
        }
    }

    function setProgress(code as String, pos as Number, done as Boolean) as Void {
        var s = getSermon(code);
        if (s != null) {
            s["pos"] = pos;
            s["done"] = done;
            Application.Storage.setValue(sermonKey(code), s);
        }
    }

    function currentCode() as String? {
        return Application.Storage.getValue(KEY_CUR) as String?;
    }

    // The catalog's audio id: exactly 128 lowercase hex characters. Anything
    // else is refused so a bad catalog can't steer requests elsewhere.
    function isValidHash(h) as Boolean {
        if (!(h instanceof String) || h.length() != 128) {
            return false;
        }
        var chars = h.toCharArray();
        for (var i = 0; i < chars.size(); i++) {
            var c = chars[i];
            if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) {
                return false;
            }
        }
        return true;
    }

    // Same layout as AUDIO_RE in catalog/build_catalog.py.
    function audioUrl(hash as String) as String {
        return AUDIO_HOST + hash.substring(0, 3) + "/" + hash + ".m4a";
    }

    // "65-0117" -> 650117*100 + suffix letter, so 65-0221M sorts after 65-0221.
    function sortKey(code as String) as Number {
        if (code.length() < 7) {
            return 0;
        }
        var n = (code.substring(0, 2) + code.substring(3, 7)).toNumber();
        var key = (n == null ? 0 : n) * 100;
        if (code.length() > 7) {
            key += code.substring(7, 8).toCharArray()[0].toNumber() - 64;
        }
        return key;
    }

    function sortNewestFirst(list as Array<String>) as Array<String> {
        for (var i = 1; i < list.size(); i++) {
            var item = list[i];
            var k = sortKey(item);
            var j = i - 1;
            while (j >= 0 && sortKey(list[j]) < k) {
                list[j + 1] = list[j];
                j--;
            }
            list[j + 1] = item;
        }
        return list;
    }

    // 4360 -> "1:12:40", 95 -> "1:35"
    function fmtTime(sec as Number) as String {
        var h = sec / 3600;
        var m = (sec % 3600) / 60;
        var s = sec % 60;
        if (h > 0) {
            return h + ":" + m.format("%02d") + ":" + s.format("%02d");
        }
        return m + ":" + s.format("%02d");
    }

    function status(s as Dictionary) as String {
        // Tolerate records saved without these fields rather than crash.
        var mins = num(s["m"], 0);
        var len = mins > 0 ? " · " + mins + " min" : "";
        if (s["done"] == true) { return "Heard" + len; }
        var pos = num(s["pos"], 0);
        if (pos > 0) { return mins > 0 ? fmtTime(pos) + " / " + fmtTime(mins * 60) : "At " + fmtTime(pos); }
        return "New" + len;
    }
}
