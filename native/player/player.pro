TEMPLATE = lib
TARGET = loopframeplayer
CONFIG += plugin c++17 link_pkgconfig
QT += qml quick
PKGCONFIG += gstreamer-app-1.0 libavcodec libavutil
SOURCES += plugin.cpp motionpreview.cpp previewdecode.cpp
HEADERS += motionpreview.h previewdecode.h previewcodec.h
