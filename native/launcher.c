#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* Lomiri starts Click apps in the package root. Pass URLs as application data:
 * a positional URL would tell qmlscene to load it as QML. */
int main(int argc, char **argv)
{
    char *args[] = {"qmlscene", "-I", "qml", "qml/Main.qml", NULL, NULL, NULL};
    size_t next = 4;
    const char *backend = getenv("QT_MULTIMEDIA_PREFERRED_PLUGINS");
    if (backend && strstr(backend, "gstreamermediaplayer")) {
        const char *old = getenv("GST_PLUGIN_FEATURE_RANK");
        char *rank = NULL;
        /* libde265 can keep a decoder pad locked across Qt Multimedia clips.
         * Preserve every other GStreamer preference, including hardware plugins. */
        if (asprintf(&rank, "%s%slibde265dec:NONE", old ? old : "", old && *old ? "," : "") < 0 ||
            setenv("GST_PLUGIN_FEATURE_RANK", rank, 1) != 0) {
            perror("Loopframe GStreamer configuration");
            return 1;
        }
        free(rank);
        args[next++] = "--gstreamer";
    }

    if (argc > 1 && strncmp(argv[1], "https://", 8) == 0 &&
        asprintf(&args[next], "--loopframe-url=%s", argv[1]) < 0) {
        perror("Loopframe launch URL");
        return 1;
    }
    execvp(args[0], args);
    perror("Loopframe qmlscene");
    return 1;
}
