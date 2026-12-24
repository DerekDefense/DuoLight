#include "duo.h"
#include "Limelight.h"
#include <stdarg.h>
#include <stdio.h>

static void (*sink)(const char *);

static void receive(const char *format, ...) {
    char text[1024];
    va_list args;
    va_start(args, format);
    vsnprintf(text, sizeof text, format, args);
    va_end(args);
    if (sink) sink(text);
}

void duo_set_log(void (*line)(const char *)) {
    sink = line;
    LiSetLoggingCallback(receive);
}
