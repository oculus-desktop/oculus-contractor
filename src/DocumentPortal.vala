/*
 * Copyright 2026 Oculus Desktop
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/**
 * Grants a Flatpak app access to single files and folders through the document portal, and takes it back.
 */
public class Contractor.DocumentPortal : Object {
    private const string BUS_NAME = "org.freedesktop.portal.Documents";
    private const string OBJECT_PATH = "/org/freedesktop/portal/documents";
    private const string INTERFACE = "org.freedesktop.portal.Documents";
    private const uint32 FLAG_DIRECTORY = 8;

    private DBusConnection bus;

    public DocumentPortal () throws Error {
        bus = Bus.get_sync (BusType.SESSION);
    }

    /**
     * Returns the path the app sees. Every grant is a new document (nothing is reused), so deleting it later
     * cannot end a grant that some other job holds.
     */
    public async string grant (string app_id, string path, bool writable, out string doc_id) throws Error {
        var fd = Posix.open (path, O_PATH | Posix.O_CLOEXEC);
        if (fd < 0) {
            throw new IOError.FAILED ("Cannot open '%s': %s", path, Posix.strerror (Posix.errno));
        }

        var fds = new UnixFDList ();
        int handle = -1;
        try {
            handle = fds.append (fd);
        } finally {
            Posix.close (fd);
        }

        string[] permissions = { "read" };
        if (writable) {
            permissions += "write";
        }

        var handles = new VariantBuilder (new VariantType ("ah"));
        handles.add ("h", handle);

        var flags = FileUtils.test (path, FileTest.IS_DIR) ? FLAG_DIRECTORY : 0;
        var reply = yield bus.call_with_unix_fd_list (
            BUS_NAME, OBJECT_PATH, INTERFACE, "AddFull",
            new Variant ("(@ahus@as)", handles.end (), flags, app_id, new Variant.strv (permissions)),
            new VariantType ("(asa{sv})"), DBusCallFlags.NONE, -1, fds, null, null
        );

        doc_id = reply.get_child_value (0).get_child_value (0).get_string ();
        var mount_point = reply.get_child_value (1).lookup_value ("mountpoint", VariantType.BYTESTRING);
        if (doc_id == "" || mount_point == null) {
            throw new IOError.FAILED ("The document portal did not export '%s'", path);
        }

        return Path.build_filename (mount_point.get_bytestring (), doc_id, Path.get_basename (path));
    }

    /* The ids of the documents @app_id has access to */
    public async GenericSet<string> list (string app_id) throws Error {
        var reply = yield bus.call (
            BUS_NAME, OBJECT_PATH, INTERFACE, "List", new Variant ("(s)", app_id), new VariantType ("(a{say})"),
            DBusCallFlags.NONE, -1
        );

        var ids = new GenericSet<string> (str_hash, str_equal);
        var documents = reply.get_child_value (0);
        for (var i = 0; i < documents.n_children (); i++) {
            ids.add (documents.get_child_value (i).get_child_value (0).get_string ());
        }

        return ids;
    }

    /* Ends @app_id's access to a document it was given by someone else, such as its own file chooser */
    public async void withdraw (string doc_id, string app_id) {
        string[] permissions = { "read", "write", "grant-permissions", "delete" };
        try {
            yield bus.call (
                BUS_NAME, OBJECT_PATH, INTERFACE, "RevokePermissions",
                new Variant ("(ss@as)", doc_id, app_id, new Variant.strv (permissions)), null, DBusCallFlags.NONE, -1
            );
        } catch (Error e) {
            warning ("Could not revoke document %s: %s", doc_id, e.message);
        }
    }

    public async void revoke (string doc_id) {
        try {
            yield bus.call (
                BUS_NAME, OBJECT_PATH, INTERFACE, "Delete", new Variant ("(s)", doc_id), null, DBusCallFlags.NONE, -1
            );
        } catch (Error e) {
            warning ("Could not revoke document %s: %s", doc_id, e.message);
        }
    }

    [CCode (cname = "O_PATH", cheader_filename = "fcntl.h")]
    private extern const int O_PATH;
}
