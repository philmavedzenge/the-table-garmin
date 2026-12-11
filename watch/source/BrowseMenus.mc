import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

// "Get sermons": browse the catalog by year, tick sermons to queue them,
// then download the queue over Wi-Fi. Catalog lists come through the phone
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

function yearLabel(y as Dictionary) as String {
    return "19" + y["y"];
}

const NOTHING_SELECTED = "Nothing selected yet";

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
    m.addItem(new WatchUi.MenuItem("Browse by year", "Phone needed", :browse, null));
    m.addItem(new WatchUi.MenuItem("Selected", queueSubLabel(), :queue, null));
    m.addItem(new WatchUi.MenuItem("Download now", "Uses Wi-Fi", :sync, null));
    return m;
}

class GetSermonsDelegate extends WatchUi.Menu2InputDelegate {
    private var _menu as WatchUi.Menu2;

    function initialize(menu as WatchUi.Menu2) {
        Menu2InputDelegate.initialize();
        _menu = menu;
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
        if (id == :browse) {
            new CatalogRequest("years.json", "years", method(:onYears)).start();
        } else if (id == :queue) {
            var q = Library.queueCodes();
            if (q.size() == 0) {
                showMessage(NOTHING_SELECTED);
                return;
            }
            var menu = new WatchUi.CheckboxMenu({:title => "Selected"});
            for (var i = 0; i < q.size(); i++) {
                var s = Library.getQueued(q[i]);
                if (s != null) {
                    menu.addItem(new WatchUi.CheckboxMenuItem(q[i] + " " + s["t"], s["m"] + " min · untick to remove", q[i], true, null));
                }
            }
            WatchUi.pushView(menu, new QueueDelegate(self), WatchUi.SLIDE_LEFT);
        } else if (id == :sync) {
            if (Library.queueCodes().size() == 0) {
                showMessage(NOTHING_SELECTED);
            } else {
                Communications.startSync();
            }
        }
    }

    function onYears(years as Array, doc as Dictionary) as Void {
        var ps = doc["ps"];
        var pageSize = ps instanceof Number ? ps : 30;
        var menu = new WatchUi.Menu2({:title => "Year"});
        for (var i = 0; i < years.size(); i++) {
            var y = years[i] as Dictionary;
            y["ps"] = pageSize;
            menu.addItem(new WatchUi.MenuItem(yearLabel(y), y["n"] + " sermons", y, null));
        }
        WatchUi.switchToView(menu, new YearDelegate(self), WatchUi.SLIDE_LEFT);
    }
}

// ---------- Loading a catalog file ----------

// Fetches one catalog file behind a spinner. On success the callback gets
// the Array under `key` (and the whole document) and should switchToView
// over the spinner. On failure the spinner is closed and an error shown.
// If the user backs out, any late reply is ignored.
class CatalogRequest {
    private var _path as String;
    private var _key as String;
    private var _cb as Method;
    private var _cancelled as Boolean = false;

    function initialize(path as String, key as String, cb as Method) {
        _path = path;
        _key = key;
        _cb = cb;
    }

    function start() as Void {
        WatchUi.pushView(new WatchUi.ProgressBar("Loading…", null), new LoadingDelegate(self), WatchUi.SLIDE_IMMEDIATE);
        Communications.makeWebRequest(Library.CATALOG_URL + _path, null, {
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
        _cb.invoke(list, data);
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

// ---------- Year -> pages -> sermons ----------

class YearDelegate extends WatchUi.Menu2InputDelegate {
    private var _root as GetSermonsDelegate;
    private var _year as Dictionary? = null;
    private var _page as Number = 1;

    function initialize(root as GetSermonsDelegate) {
        Menu2InputDelegate.initialize();
        _root = root;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var y = item.getId() as Dictionary;
        var pages = y["p"] as Number;
        if (pages == 1) {
            openPage(y, 1);
            return;
        }
        // Several pages: show "1–30", "31–60", ...
        var total = y["n"] as Number;
        var size = y["ps"] as Number;
        var menu = new WatchUi.Menu2({:title => yearLabel(y)});
        for (var p = 1; p <= pages; p++) {
            var to = p * size > total ? total : p * size;
            menu.addItem(new WatchUi.MenuItem(((p - 1) * size + 1) + "–" + to, null, p, null));
        }
        WatchUi.pushView(menu, new PageDelegate(self, y), WatchUi.SLIDE_LEFT);
    }

    function openPage(y as Dictionary, page as Number) as Void {
        _year = y;
        _page = page;
        new CatalogRequest(y["y"] + "-" + page + ".json", "s", method(:onPage)).start();
    }

    function onPage(list as Array, doc as Dictionary) as Void {
        var y = _year as Dictionary;
        var title = yearLabel(y) + ((y["p"] as Number) > 1 ? " (" + _page + ")" : "");
        var menu = new WatchUi.CheckboxMenu({:title => title});
        for (var i = 0; i < list.size(); i++) {
            var s = list[i] as Dictionary;
            var code = s["c"] as String;
            var onWatch = Library.isOnWatch(code);
            var sub = onWatch ? "On watch" : s["p"] + " · " + s["m"] + " min";
            menu.addItem(new WatchUi.CheckboxMenuItem(code + " " + s["t"], sub, s, onWatch || Library.isQueued(code), null));
        }
        WatchUi.switchToView(menu, new SermonPickDelegate(_root), WatchUi.SLIDE_LEFT);
    }
}

class PageDelegate extends WatchUi.Menu2InputDelegate {
    private var _yearDelegate as YearDelegate;
    private var _year as Dictionary;

    function initialize(yd as YearDelegate, year as Dictionary) {
        Menu2InputDelegate.initialize();
        _yearDelegate = yd;
        _year = year;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        _yearDelegate.openPage(_year, item.getId() as Number);
    }
}

class SermonPickDelegate extends WatchUi.Menu2InputDelegate {
    private var _root as GetSermonsDelegate;

    function initialize(root as GetSermonsDelegate) {
        Menu2InputDelegate.initialize();
        _root = root;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var box = item as WatchUi.CheckboxMenuItem;
        var s = box.getId() as Dictionary;
        var code = s["c"] as String;
        if (Library.isOnWatch(code)) {
            box.setChecked(true);
            showMessage("Already on watch");
        } else if (box.isChecked()) {
            if (!Library.isValidHash(s["h"])) {
                box.setChecked(false);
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
        var box = item as WatchUi.CheckboxMenuItem;
        var code = box.getId() as String;
        if (box.isChecked()) {
            // Re-ticked after unticking: the queued details were deleted, so
            // it has to be picked again from the year list.
            box.setChecked(false);
            showMessage("Pick it again under Browse");
        } else {
            Library.dequeue(code);
        }
        _root.refresh();
    }
}
