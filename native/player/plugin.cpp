#include "motionpreview.h"
#include <QQmlExtensionPlugin>
#include <qqml.h>

class PlayerPlugin final : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<MotionPreview>(uri, 1, 0, "MotionPreview");
    }
};

#include "plugin.moc"
