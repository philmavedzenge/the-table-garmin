import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

// "Get sermons": browse the catalog by year, title or length, tick sermons
// to queue them, then download the queue over Wi-Fi from the Selected list. Catalog lists come through the phone
// (Garmin Connect app), so the phone must be connected while browsing.

function showMessage(text as String) as Void {
    if (WatchUi has :showToast) {
        WatchUi.showToast(text, null);
    } else {
        WatchUi.pushView(new MessageView(text), new WatchUi.BehaviorDelegate(), WatchUi.SLIDE_IMMEDIATE);
    }
}

function queueSubLabel() as String {
    return Library.queueCodes().size() + " to download";
}

const NOTHING_SELECTED = "Nothing selected yet";

// Replaces the loading spinner with a loaded list, or closes the spinner with
// a message if the catalog gave nothing usable (an empty menu shows blank).
function showLoaded(menu as WatchUi.Menu2, rows as Number, delegate as WatchUi.Menu2InputDelegate) as Void {
    if (rows == 0) {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        showMessage("Nothing to show");
        return;
    }
    WatchUi.switchToView(menu, delegate, WatchUi.SLIDE_LEFT);
}

class MessageView extends WatchUi.View {
    private var _text as String;
    function initialize(text as String) {
        View.initialize();
        _text = text;
    }
    function onUpdate(dc as Graphics.Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        dc.drawText(dc.getWidth() / 2, dc.getHeight() / 2, Graphics.FONT_SMALL, _text,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }
}

// ---------- Root ----------

function buildGetSermonsMenu() as WatchUi.Menu2 {
    var m = new WatchUi.Menu2({:title => "Get sermons"});
    m.addItem(new WatchUi.MenuItem("By year", "Phone needed", :year, null));
    m.addItem(new WatchUi.MenuItem("By title", "A–Z", :letter, null));
    m.addItem(new WatchUi.MenuItem("By length", "Minutes", :length, null));
    m.addItem(new WatchUi.MenuItem("Selected", queueSubLabel(), :queue, null));
    return m;
}

class GetSermonsDelegate extends WatchUi.Menu2InputDelegate {
    private var _menu as WatchUi.Menu2;
    private var _fromList as Boolean;

    // fromList: opened from the sermons list rather than from "Add music".
    function initialize(menu as WatchUi.Menu2, fromList as Boolean) {
        Menu2InputDelegate.initialize();
        _menu = menu;
        _fromList = fromList;
    }

    // Keep the "Selected" count current when coming back from a submenu.
    function refresh() as Void {
        var i = _menu.findItemById(:queue);
        if (i >= 0) {
            _menu.getItem(i).setSubLabel(queueSubLabel());
        }
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :year) {
            new GroupBrowser(self, "years.json", "", "Year").start();
        } else if (id == :letter) {
            new GroupBrowser(self, "letters.json", "L-", "Title").start();
        } else if (id == :length) {
            new GroupBrowser(self, "lengths.json", "M-", "Length").start();
        } else if (id == :queue) {
            var q = Library.queueCodes();
            var menu = new ScrollMenu("Selected");
            var rows = 0;
            for (var i = 0; i < q.size(); i++) {
                var s = Library.getQueued(q[i]);
                if (s == null) {
                    Library.dequeue(q[i]);  // details lost: can't download it
                    continue;
                }
                menu.addItem(new ScrollItem(q[i], Library.label(q[i], s), (s["m"] instanceof Number ? s["m"] + " min · " : "") + "untick to remove", true, true));
                rows++;
            }
            if (rows == 0) {
                refresh();
                showMessage(NOTHING_SELECTED);
                return;
            }
            menu.addItem(new ScrollItem(:sync, "Download now", "Uses Wi-Fi", false, false));
            WatchUi.pushView(menu, new QueueDelegate(self), WatchUi.SLIDE_LEFT);
        }
    }

    // "Download now" at the bottom of the Selected list. The watch comes
    // back to the screen it left, so leave the Selected list first, and Get
    // sermons too when it was opened from the sermons list: the new
    // downloads show there.
    function download() as Void {
        if (Library.queueCodes().size() == 0) {
            showMessage(NOTHING_SELECTED);
            return;
        }
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        if (_fromList) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        }
        Communications.startSync();
    }
}

// ---------- Loading catalog files ----------

// Fetches one or more catalog files in turn behind a spinner and joins the
// Arrays found under `key`. On success the callback gets the joined Array
// and should switchToView over the spinner. On failure the spinner is
// closed and an error shown. If the user backs out, late replies are ignored.
class CatalogRequest {
    private var _paths as Array<String>;
    private var _key as String;
    private var _cb as Method;
    private var _cancelled as Boolean = false;
    private var _next as Number = 0;
    private var _items as Array = [];

    function initialize(paths as Array<String>, key as String, cb as Method) {
        _paths = paths;
        _key = key;
        _cb = cb;
    }

    function start() as Void {
        WatchUi.pushView(new WatchUi.ProgressBar("Loading…", null), new LoadingDelegate(self), WatchUi.SLIDE_IMMEDIATE);
        fetchNext();
    }

    private function fetchNext() as Void {
        Communications.makeWebRequest(Library.CATALOG_URL + _paths[_next], null, {
            :method => Communications.HTTP_REQUEST_METHOD_GET,
            :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
        }, method(:onResponse));
    }

    function cancel() as Void {
        _cancelled = true;
        Communications.cancelAllRequests();
    }

    function onResponse(code as Number, data as Dictionary or String or Null) as Void {
        if (_cancelled) {
            return;
        }
        var list = (code == 200 && data instanceof Dictionary) ? data[_key] : null;
        if (!(list instanceof Array)) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            showMessage(code == Communications.BLE_CONNECTION_UNAVAILABLE
                ? "Connect your phone to browse"
                : "Couldn't load list (" + code + ")");
            return;
        }
        _items.addAll(list);
        _next++;
        if (_next < _paths.size()) {
            fetchNext();
        } else {
            _cb.invoke(_items);
        }
    }
}

class LoadingDelegate extends WatchUi.BehaviorDelegate {
    private var _request as CatalogRequest;

    function initialize(request as CatalogRequest) {
        BehaviorDelegate.initialize();
        _request = request;
    }

    function onBack() as Boolean {
        _request.cancel();
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        return true;
    }
}

// ---------- Group (year / letter / length) -> sermons ----------

// Loads a catalog index (years.json, letters.json or lengths.json), shows
// its groups, and opens the chosen group as one list of sermons. Group
// pages are named <prefix><key>-<page>.json.
class GroupBrowser {
    private var _root as GetSermonsDelegate;
    private var _index as String;
    private var _prefix as String;
    private var _title as String;

    function initialize(root as GetSermonsDelegate, index as String, prefix as String, title as String) {
        _root = root;
        _index = index;
        _prefix = prefix;
        _title = title;
    }

    function start() as Void {
        new CatalogRequest([_index], "groups", method(:onGroups)).start();
    }

    function onGroups(groups as Array) as Void {
        var menu = new WatchUi.Menu2({:title => _title});
        var rows = 0;
        for (var i = 0; i < groups.size(); i++) {
            var g = groups[i];
            // Skip malformed entries rather than crash on a bad catalog.
            // Pages are limited to 1-20 (the largest group has 7).
            if (!(g instanceof Dictionary) || !(g["label"] instanceof String)
                    || !(g["n"] instanceof Number) || !(g["p"] instanceof Number)
                    || (g["p"] as Number) < 1 || (g["p"] as Number) > 20
                    || !Library.isSafeKey(g["k"])) {
                continue;
            }
            menu.addItem(new WatchUi.MenuItem(g["label"] as String, g["n"] + " sermons", g, null));
            rows++;
        }
        showLoaded(menu, rows, new GroupDelegate(_root, _prefix));
    }
}

class GroupDelegate extends WatchUi.Menu2InputDelegate {
    private var _root as GetSermonsDelegate;
    private var _prefix as String;
    private var _label as String = "";

    function initialize(root as GetSermonsDelegate, prefix as String) {
        Menu2InputDelegate.initialize();
        _root = root;
        _prefix = prefix;
    }

    // The catalog is stored in pages; load them all and show one list.
    function onSelect(item as WatchUi.MenuItem) as Void {
        var g = item.getId() as Dictionary;
        _label = g["label"] as String;
        var paths = [] as Array<String>;
        for (var p = 1; p <= (g["p"] as Number); p++) {
            paths.add(_prefix + g["k"] + "-" + p + ".json");
        }
        new CatalogRequest(paths, "s", method(:onLoaded)).start();
    }

    function onLoaded(list as Array) as Void {
        var menu = new ScrollMenu(_label);
        var rows = 0;
        for (var i = 0; i < list.size(); i++) {
            var s = list[i];
            if (!(s instanceof Dictionary) || !Library.isValidCode(s["c"]) || !(s["t"] instanceof String)
                    || !(s["p"] instanceof String) || !(s["m"] instanceof Number)) {
                continue;  // malformed catalog entry
            }
            var code = s["c"] as String;
            var onWatch = Library.isOnWatch(code);
            var sub = onWatch ? "On watch" : s["p"] + " · " + s["m"] + " min";
            menu.addItem(new ScrollItem(s, Library.label(code, s), sub, true, onWatch || Library.isQueued(code)));
            rows++;
        }
        showLoaded(menu, rows, new SermonPickDelegate(_root));
    }
}

class SermonPickDelegate extends WatchUi.Menu2InputDelegate {
    private var _root as GetSermonsDelegate;

    function initialize(root as GetSermonsDelegate) {
        Menu2InputDelegate.initialize();
        _root = root;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var box = item as ScrollItem;
        var s = box.getId() as Dictionary;
        var code = s["c"] as String;
        box.toggle();
        if (Library.isOnWatch(code)) {
            box.setOn(true);
            showMessage("Already on watch");
        } else if (box.isOn()) {
            if (!Library.isValidHash(s["h"])) {
                box.setOn(false);
                showMessage("Can't download this one");
                return;
            }
            Library.enqueue(s);
        } else {
            Library.dequeue(code);
        }
        _root.refresh();
    }
}

class QueueDelegate extends WatchUi.Menu2InputDelegate {
    private var _root as GetSermonsDelegate;

    function initialize(root as GetSermonsDelegate) {
        Menu2InputDelegate.initialize();
        _root = root;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        if (item.getId() == :sync) {
            _root.download();
            return;
        }
        var box = item as ScrollItem;
        var code = box.getId() as String;
        if (box.toggle()) {
            // Re-ticked after unticking: the queued details were deleted, so
            // it has to be picked again from the catalog lists.
            box.setOn(false);
            showMessage("Pick it again to add it back");
        } else {
            Library.dequeue(code);
        }
        _root.refresh();
    }
}
