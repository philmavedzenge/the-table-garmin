import Toybox.Lang;
import Toybox.Media;
import Toybox.WatchUi;

// "My sermons": what's on the watch, with where you stopped. Pick one to
// resume, restart or delete it. The list is checked again each time it comes
// back on screen (after a download, a delete or listening), so new sermons
// and resume points show without reopening the app.

class MySermonsMenu extends ScrollMenu {
    private var _shown as String? = null;
    private var _lastId as Object? = null;
    private var _fresh as Boolean = true;

    function initialize() {
        ScrollMenu.initialize(Library.appName());
        rebuild();
    }

    function onShow() as Void {
        ScrollMenu.onShow();
        if (_fresh) {
            _fresh = false;  // just built in initialize
            return;
        }
        rebuild();
    }

    // The row to keep highlighted when the list is rebuilt.
    function remember(id as Object) as Void {
        _lastId = id;
    }

    private function rebuild() as Void {
        Library.reconcile();
        var lib = Library.libCodes();
        var rows = [] as Array<ScrollItem>;
        var key = "";
        for (var i = 0; i < lib.size(); i++) {
            var s = Library.getSermon(lib[i]);
            if (s == null) {
                continue;  // lost since reconcile above; it will drop it next time
            }
            var label = Library.label(lib[i], s);
            var sub = Library.status(s);
            rows.add(new ScrollItem(lib[i], label, sub, false, false));
            key += label + "|" + sub + "\n";
        }
        if (key.equals(_shown)) {
            return;
        }
        _shown = key;
        while (deleteItem(0) == true) {
        }
        for (var i = 0; i < rows.size(); i++) {
            addItem(rows[i]);
        }
        addItem(new ScrollItem(:get, "Get sermons…", rows.size() == 0 ? "None on watch yet" : null, false, false));
        var at = _lastId == null ? -1 : findItemById(_lastId);
        if (at < 0) {
            at = 0;  // that row is gone (deleted): start from the top
            _lastId = null;
        }
        setFocus(at);
    }
}

class MySermonsDelegate extends WatchUi.Menu2InputDelegate {
    private var _menu as MySermonsMenu;

    function initialize(menu as MySermonsMenu) {
        Menu2InputDelegate.initialize();
        _menu = menu;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        _menu.remember(id as Object);
        if (id == :get) {
            var m = buildGetSermonsMenu();
            WatchUi.pushView(m, new GetSermonsDelegate(m, true), WatchUi.SLIDE_LEFT);
            return;
        }
        var code = id as String;
        var s = Library.getSermon(code);
        if (s == null) { return; }
        var actions = new WatchUi.Menu2({:title => code});
        var pos = Library.num(s["pos"], 0);
        if (pos > 0 && s["done"] != true) {
            actions.addItem(new WatchUi.MenuItem("Resume", "from " + Library.fmtTime(pos), :resume, null));
            actions.addItem(new WatchUi.MenuItem("Play from start", null, :restart, null));
        } else {
            actions.addItem(new WatchUi.MenuItem("Play", Library.str(s["t"]), :restart, null));
        }
        actions.addItem(new WatchUi.MenuItem("Delete from watch", null, :delete, null));
        WatchUi.pushView(actions, new SermonActionDelegate(code), WatchUi.SLIDE_LEFT);
    }
}

class SermonActionDelegate extends WatchUi.Menu2InputDelegate {
    private var _code as String;

    function initialize(code as String) {
        Menu2InputDelegate.initialize();
        _code = code;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :resume || id == :restart) {
            Library.setStart(_code, id == :restart);
            Media.startPlayback(null);
        } else if (id == :delete) {
            WatchUi.pushView(new WatchUi.Confirmation("Delete " + _code + "?"),
                new DeleteConfirmDelegate(_code), WatchUi.SLIDE_IMMEDIATE);
        }
    }
}

class DeleteConfirmDelegate extends WatchUi.ConfirmationDelegate {
    private var _code as String;

    function initialize(code as String) {
        ConfirmationDelegate.initialize();
        _code = code;
    }

    function onResponse(response as WatchUi.Confirm) as Boolean {
        if (response == WatchUi.CONFIRM_YES) {
            if (Library.deleteSermon(_code)) {
                // Leave the actions menu too; the Confirmation closes itself.
                // The list drops the row when it comes back on screen.
                WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            } else {
                // Stay on the actions menu so the message isn't popped away.
                showMessage("Couldn't delete " + _code);
            }
        }
        return true;
    }
}
