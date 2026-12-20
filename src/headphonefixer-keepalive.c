/* headphonefixer-keepalive SECONDS
 *
 * Holds an mce CPU keepalive for SECONDS, renewing it as mce's period
 * requires, then releases it. mce ties a keepalive to the requesting D-Bus
 * connection, so a one-shot dbus-send cannot hold one; this process stays
 * connected until it is done or killed.
 */
#include <dbus/dbus.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static volatile sig_atomic_t stop = 0;
static void on_signal(int sig) { (void)sig; stop = 1; }

static DBusMessage *call(DBusConnection *c, const char *method, const char *ctx, DBusError *err)
{
    DBusMessage *m = dbus_message_new_method_call("com.nokia.mce", "/com/nokia/mce/request",
                                                  "com.nokia.mce.request", method);
    if (!m) return NULL;
    dbus_message_append_args(m, DBUS_TYPE_STRING, &ctx, DBUS_TYPE_INVALID);
    DBusMessage *r = dbus_connection_send_with_reply_and_block(c, m, 5000, err);
    dbus_message_unref(m);
    return r;
}

int main(int argc, char **argv)
{
    int seconds = argc > 1 ? atoi(argv[1]) : 10;
    const char *ctx = "headphonefixer";
    if (seconds <= 0) seconds = 10;

    signal(SIGTERM, on_signal);
    signal(SIGINT, on_signal);

    DBusError err;
    dbus_error_init(&err);
    DBusConnection *c = dbus_bus_get_private(DBUS_BUS_SYSTEM, &err);
    if (!c) {
        fprintf(stderr, "headphonefixer-keepalive: %s\n", err.message ? err.message : "no system bus");
        return 1;
    }

    int period = 60;
    DBusMessage *r = call(c, "req_cpu_keepalive_period", ctx, &err);
    if (r) {
        dbus_int32_t p = 0;
        if (dbus_message_get_args(r, NULL, DBUS_TYPE_INT32, &p, DBUS_TYPE_INVALID) && p > 0)
            period = p;
        dbus_message_unref(r);
    }
    dbus_error_free(&err);

    int renew = period / 2 > 1 ? period / 2 : 1;
    int left = seconds;
    while (left > 0 && !stop) {
        r = call(c, "req_cpu_keepalive_start", ctx, &err);
        if (r) dbus_message_unref(r);
        dbus_error_free(&err);
        int chunk = left < renew ? left : renew;
        for (int i = 0; i < chunk && !stop; ++i)
            sleep(1);
        left -= chunk;
    }

    r = call(c, "req_cpu_keepalive_stop", ctx, &err);
    if (r) dbus_message_unref(r);
    dbus_error_free(&err);
    dbus_connection_close(c);
    dbus_connection_unref(c);
    return 0;
}
