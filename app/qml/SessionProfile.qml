import QtWebEngine 1.10
import Qt.labs.platform 1.1 as Platform

WebEngineProfile {
    function appPath(location) {
        const path = decodeURIComponent(String(Platform.StandardPaths.writableLocation(location))
                                        .replace(/^file:\/\//, "")).replace(/\/$/, "")
        return (/\/loopframe\.sovadev$/.test(path) ? path : path + "/loopframe.sovadev") + "/QtWebEngine/tiktok"
    }
    storageName: "tiktok"
    offTheRecord: false
    persistentStoragePath: appPath(Platform.StandardPaths.GenericDataLocation)
    cachePath: appPath(Platform.StandardPaths.GenericCacheLocation)
    persistentCookiesPolicy: WebEngineProfile.ForcePersistentCookies
}
