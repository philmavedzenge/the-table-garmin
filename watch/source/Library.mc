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

    // Change this to where the catalog JSON is published (must end in "/").
    const CATALOG_URL = "https://philmavedzenge.github.io/the-table-garmin/";
    // Relay (relay/worker.js) that serves the audio as audio/mp4, which Garmin requires.
    const AUDIO_HOST = "https://the-table-audio.thetable-sermons.workers.dev/repo/";

    function codes(key as String) as Array<String> {
        var v = Application.Storage.getValue(key);
        return v == null ? ([] as Array<String>) : v as Array<String>;
    }

    function queueCodes() as Array<String> { return codes("queue"); }
    function libCodes() as Array<String> { return codes("lib"); }

    function isQueued(code as String) as Boolean { return queueCodes().indexOf(code) >= 0; }
    function isOnWatch(code as String) as Boolean { return libCodes().indexOf(code) >= 0; }

    function getQueued(code as String) as Dictionary? {
        return Application.Storage.getValue("q:" + code) as Dictionary?;
    }

    function getSermon(code as String) as Dictionary? {
        return Application.Storage.getValue("s:" + code) as Dictionary?;
    }

    function enqueue(s as Dictionary) as Void {
        var code = s["c"] as String;
        var q = queueCodes();
        if (q.indexOf(code) < 0) {
            q.add(code);
            Application.Storage.setValue("q:" + code, s);
            Application.Storage.setValue("queue", q);
        }
    }

    function dequeue(code as String) as Void {
        var q = queueCodes();
        q.remove(code);
        Application.Storage.setValue("queue", q);
        Application.Storage.deleteValue("q:" + code);
    }

    // Called by the sync when a download finishes.
    function addDownloaded(s as Dictionary, refId as Object) as Void {
        var code = s["c"] as String;
        Application.Storage.setValue("s:" + code, {
            "c" => code, "t" => s["t"], "p" => s["p"], "m" => s["m"],
            "id" => refId, "pos" => 0, "done" => false
        });
        var lib = libCodes();
        if (lib.indexOf(code) < 0) {
            lib.add(code);
            Application.Storage.setValue("lib", sortNewestFirst(lib));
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
        for (var i = 0; i < lib.size(); i++) {
            var s = getSermon(lib[i]);
            if (s != null) {
                known[s["id"]] = true;
            }
        }
        var changed = false;
        var it = Media.getContentRefIter({:contentType => Media.CONTENT_TYPE_AUDIO});
        var ref = it.next();
        while (ref != null) {
            var id = ref.getId();
            if (!known.hasKey(id)) {
                var title = null;
                try {
                    title = Media.getCachedContentObj(ref).getMetadata().title;
                } catch (e) {
                }
                var code = codeFromTitle(title);
                if (code != null && lib.indexOf(code) < 0) {
                    var q = getQueued(code);
                    Application.Storage.setValue("s:" + code, {
                        "c" => code,
                        "t" => q != null ? q["t"] : cleanTitle(title as String, code),
                        "p" => q != null ? q["p"] : "",
                        "m" => q != null ? q["m"] : 0,
                        "id" => id, "pos" => 0, "done" => false
                    });
                    lib.add(code);
                    changed = true;
                    if (q != null) {
                        dequeue(code);
                    }
                }
            }
            ref = it.next();
        }
        if (changed) {
            Application.Storage.setValue("lib", sortNewestFirst(lib));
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

    function deleteSermon(code as String) as Void {
        var s = getSermon(code);
        if (s != null) {
            try {
                Media.deleteCachedItem(new Media.ContentRef(s["id"], Media.CONTENT_TYPE_AUDIO));
            } catch (e) {
                // Already gone from the media cache; just forget it.
            }
        }
        var lib = libCodes();
        lib.remove(code);
        Application.Storage.setValue("lib", lib);
        Application.Storage.deleteValue("s:" + code);
        if (code.equals(Application.Storage.getValue("cur"))) {
            Application.Storage.deleteValue("cur");
        }
    }

    function codeForRefId(refId as Object) as String? {
        var lib = libCodes();
        for (var i = 0; i < lib.size(); i++) {
            var s = getSermon(lib[i]);
            if (s != null && s["id"].equals(refId)) {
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
        Application.Storage.setValue("cur", code);
        if (fromBeginning) {
            setProgress(code, 0, false);
        }
    }

    function setProgress(code as String, pos as Number, done as Boolean) as Void {
        var s = getSermon(code);
        if (s != null) {
            s["pos"] = pos;
            s["done"] = done;
            Application.Storage.setValue("s:" + code, s);
        }
    }

    function currentCode() as String? {
        return Application.Storage.getValue("cur") as String?;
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
        var mins = s["m"] as Number;
        var len = mins > 0 ? " · " + mins + " min" : "";
        if (s["done"] == true) { return "Heard" + len; }
        var pos = s["pos"] as Number;
        if (pos > 0) { return mins > 0 ? fmtTime(pos) + " / " + fmtTime(mins * 60) : "At " + fmtTime(pos); }
        return "New" + len;
    }
}
