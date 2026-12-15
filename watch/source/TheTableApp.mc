import Toybox.Application;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.Media;
import Toybox.WatchUi;

// Audio content provider: shows up as a music source on the watch.
class TheTableApp extends Application.AudioContentProviderApp {

    function initialize() {
        AudioContentProviderApp.initialize();
    }

    function getContentDelegate(args as Application.PersistableType) as Media.ContentDelegate {
        return new SermonContentDelegate();
    }

    function getSyncDelegate() as Communications.SyncDelegate? {
        return new SermonSync();
    }

    // Opened from the music player: the sermons on the watch.
    function getPlaybackConfigurationView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        var m = new MySermonsMenu();
        return [m, new MySermonsDelegate(m)];
    }

    // Opened from "Add music": browse and pick sermons to download.
    function getSyncConfigurationView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        var m = buildGetSermonsMenu();
        return [m, new GetSermonsDelegate(m, false)];
    }

    function getProviderIconInfo() as Media.ProviderIconInfo? {
        return new Media.ProviderIconInfo(Rez.Drawables.LauncherIcon, Layout.ACCENT);
    }
}
