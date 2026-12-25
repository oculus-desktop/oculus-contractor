/*
 * Copyright 2026 Oculus Desktop
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* The contractor service over contract files in a temporary data folder, and granted launches of a fake Flatpak app
 * through a fake document portal. */

[CCode (cname = "g_assert_cmpint", cheader_filename = "glib.h")]
extern void assert_cmpint64 (int64 n1, CompareOperator cmp, int64 n2);

private string root;
private string bin;

[DBus (name = "org.freedesktop.portal.Documents")]
public class FakePortal : Object {
    [DBus (visible = false)]
    public GenericArray<string> calls = new GenericArray<string> ();
    [DBus (visible = false)]
    public string log () {
        var all = "";
        foreach (unowned var call in calls.data) {
            all += call + "\n";
        }
        return all;
    }
    [DBus (visible = false)]
    public string mount;
    private int next = 0;

    public void add_full ([DBus (signature = "ah")] Variant handles, uint32 flags, string app_id,
                          string[] permissions, out string[] doc_ids,
                          [DBus (signature = "a{sv}")] out Variant extra) throws Error {
        var id = "doc%d".printf (++next);
        calls.add ("add %s %s flags=%u %s".printf (id, app_id, flags, string.joinv ("+", permissions)));
        doc_ids = { id };
        var values = new VariantDict ();
        values.insert_value ("mountpoint", new Variant.bytestring (mount));
        extra = values.end ();
    }

    [DBus (signature = "a{say}")]
    public Variant list (string app_id) throws Error {
        var builder = new VariantBuilder (new VariantType ("a{say}"));
        builder.add ("{s@ay}", "had-before", new Variant.bytestring ("/x"));
        return builder.end ();
    }

    public void revoke_permissions (string doc_id, string app_id, string[] permissions) throws Error {
        calls.add ("withdraw %s %s".printf (doc_id, app_id));
    }

    public void delete (string doc_id) throws Error {
        calls.add ("delete %s".printf (doc_id));
    }
}

private FakePortal portal;

private void put (string path, string contents) {
    try {
        DirUtils.create_with_parents (Path.get_dirname (path), 0700);
        FileUtils.set_contents (path, contents);
    } catch (FileError e) {
        error (e.message);
    }
}

private string slurp (string path) {
    try {
        string contents;
        FileUtils.get_contents (path, out contents);
        return contents;
    } catch (FileError e) {
        return "";
    }
}

private void script (string name, string body) {
    var path = Path.build_filename (bin, name);
    put (path, "#!/bin/sh\n" + body + "\n");
    FileUtils.chmod (path, 0755);
}

private string contract (string name, string mime_types, string exec, string extra = "") {
    return "[Contractor Entry]\nName=%s\nDescription=%s it\nIcon=document-send\nMimeType=%s\nExec=%s\n%s".printf (
        name, name, mime_types, exec, extra);
}

private void wait_for (owned SourceFunc done) {
    var until = get_monotonic_time () + 5 * TimeSpan.SECOND;
    while (!done ()) {
        assert_cmpint64 (get_monotonic_time (), CompareOperator.LT, until);
        if (!MainContext.default ().iteration (false)) {
            Thread.usleep (1000);
        }
    }
}

private string ids (Contractor.GenericContract[] contracts) {
    string[] names = {};
    foreach (var item in contracts) {
        names += item.id;
    }
    return string.joinv (",", names);
}

private void queries () {
    try {
        var service = new Contractor.DBusService ();
        // Ordered by X-Oculus-SortOrder, then by name; broken files and other files are left out
        assert_cmpstr (ids (service.list_all_contracts ()), CompareOperator.EQ, "mail,copy,small,system");

        assert_cmpstr (ids (service.get_contracts_by_mime ("text/plain")), CompareOperator.EQ, "mail,copy,small");
        assert_cmpstr (ids (service.get_contracts_by_mime ("image/png")), CompareOperator.EQ, "mail,system");
        // Every type has to be taken
        assert_cmpstr (ids (service.get_contracts_by_mimelist ({ "text/plain", "image/png" })), CompareOperator.EQ, "mail");
        assert_cmpstr (ids (service.get_contracts_by_file_size (100)), CompareOperator.EQ, "small");
        assert_cmpstr (ids (service.get_contracts_by_mime_and_file_size ("text/plain", 100)), CompareOperator.EQ, "small");
        assert_cmpstr (ids (service.get_contracts_by_mimelist_and_file_size ({ "text/plain" }, 5000)), CompareOperator.EQ, "");

        var entries = service.get_contract_entries_by_mimelist_and_file_size ({ "text/plain" }, -1);
        assert_cmpint (entries.length, CompareOperator.EQ, 3);
        assert_cmpstr (entries[1].id, CompareOperator.EQ, "copy");
        assert_cmpstr (entries[1].submenu, CompareOperator.EQ, "Files");
        assert_cmpstr (entries[1].description, CompareOperator.EQ, "Copy it");
        assert_cmpstr (entries[1].icon, CompareOperator.EQ, "document-send");
        assert_cmpint (service.list_all_contract_entries ().length, CompareOperator.EQ, 4);

        // Only in the home folder
        var home = File.new_for_path (Environment.get_home_dir ()).get_child ("a.txt").get_uri ();
        var inside = service.get_contract_entries_for_uris ({ home }, { "text/plain" }, -1);
        assert_cmpint (inside.length, CompareOperator.EQ, 3);
        var outside = service.get_contract_entries_for_uris ({ "file:///usr/a.txt" }, { "text/plain" }, -1);
        assert_cmpint (outside.length, CompareOperator.EQ, 2);
        assert_cmpstr (outside[0].id, CompareOperator.NE, "copy");
        assert_cmpstr (outside[1].id, CompareOperator.NE, "copy");
    } catch (Error e) {
        error (e.message);
    }

    var service = new Contractor.DBusService ();
    try {
        service.get_contracts_by_mime ("  ");
        assert_not_reached ();
    } catch (Error e) {
        assert_true (e is Contractor.ContractorError.NO_MIMETYPES_GIVEN);
    }
    try {
        service.execute_with_uri ("no-such", "file:///tmp/a");
        assert_not_reached ();
    } catch (Error e) {
        assert_true (e is IOError.NOT_FOUND);
    }
}

// A second contract of one ID is turned away, so it is not said to have been loaded
private void duplicates () {
    var log = new StringBuilder ();
    Log.set_default_handler ((domain, level, message) => log.append (message + "\n"));
    new Contractor.ContractSource ();
    Log.set_default_handler (Log.default_handler);

    var user = Path.build_filename (root, "home", "data", "contractor", "mail.contract");
    var system = Path.build_filename (root, "system", "contractor", "mail.contract");
    assert_true ("A contract with ID 'mail' exists already" in log.str);
    assert_true ("'%s' loaded successfully".printf (user) in log.str);
    assert_false ("'%s' loaded successfully".printf (system) in log.str);
}

private void plain_launch () {
    var log = Path.build_filename (root, "mail.log");
    try {
        var service = new Contractor.DBusService ();
        service.execute_with_uri_list ("mail", { "file:///usr/one.txt", "file:///usr/two%20words.txt" });
    } catch (Error e) {
        error (e.message);
    }
    wait_for (() => slurp (log).has_suffix ("\n"));
    assert_cmpstr (slurp (log), CompareOperator.EQ, "/usr/one.txt|/usr/two words.txt|\n");
}

private void reload () {
    var service = new Contractor.DBusService ();
    var changes = 0;
    service.contracts_changed.connect (() => changes++);
    var path = Path.build_filename (Environment.get_user_data_dir (), "contractor", "new.contract");
    put (path, contract ("Zip", "text/plain", "true %F"));
    wait_for (() => changes > 0);
    assert_true ("new" in ids (service.list_all_contracts ()));

    changes = 0;
    FileUtils.unlink (path);
    wait_for (() => changes > 0);
    assert_false ("new" in ids (service.list_all_contracts ()));
}

private void granted_launch () {
    portal.calls = new GenericArray<string> ();
    var log = Path.build_filename (root, "app.log");
    FileUtils.unlink (log);
    // The fake app notes what it was given, gives back one document it chose and one it had before
    script ("fake-app", "echo \"$@\" > '%s'\necho X-Oculus-Release=chosen\necho X-Oculus-Release=had-before".printf (log));
    var file = Path.build_filename (root, "files", "a.txt");
    put (file, "a");

    var finished = false;
    Contractor.GrantedLaunch.launch.begin (
        "org.example.App", "fake-app --open %F", false, { File.new_for_path (file) }, (obj, res) => {
            try {
                Contractor.GrantedLaunch.launch.end (res);
            } catch (Error e) {
                error (e.message);
            }
            finished = true;
        });
    wait_for (() => finished);

    // The app saw the exported path, not the real one
    assert_cmpstr (slurp (log), CompareOperator.EQ, "--open %s/doc1/a.txt\n".printf (portal.mount));
    assert_cmpstr (portal.calls[0], CompareOperator.EQ, "add doc1 org.example.App flags=0 read");
    assert_true ("withdraw chosen org.example.App\n" in portal.log ());
    assert_false ("withdraw had-before" in portal.log ());
    assert_true ("delete doc1\n" in portal.log ());
    var journal = Dir.open (Path.build_filename (Environment.get_user_runtime_dir (), "contractor-grants"));
    assert_null (journal.read_name ());
}

private void output_folder_launch () {
    portal.calls = new GenericArray<string> ();
    var file = Path.build_filename (root, "archives", "photos.zip");
    put (file, "z");
    // Writes into the folder it was given, which is the last argument
    var folder = Path.build_filename (Path.get_dirname (file), "photos");
    script ("unpack", "echo x > '%s/inside'".printf (folder));

    var finished = false;
    Contractor.GrantedLaunch.launch.begin (
        "org.example.App", "unpack %f", true, { File.new_for_path (file) }, (obj, res) => {
            try {
                Contractor.GrantedLaunch.launch.end (res);
            } catch (Error e) {
                error (e.message);
            }
            finished = true;
        });
    wait_for (() => finished);

    assert_true (FileUtils.test (Path.build_filename (folder, "inside"), FileTest.EXISTS));
    // The folder is granted writable, as a directory
    assert_true ("flags=8 read+write\n" in portal.log ());
}

private void leftovers () {
    portal.calls = new GenericArray<string> ();
    var journal = Path.build_filename (Environment.get_user_runtime_dir (), "contractor-grants");
    put (Path.build_filename (journal, "old-export"), "");
    put (Path.build_filename (journal, "old-chosen"), "org.example.App");
    var finished = false;
    Contractor.GrantedLaunch.revoke_leftovers.begin (() => finished = true);
    wait_for (() => finished);
    assert_true ("delete old-export\n" in portal.log ());
    assert_true ("withdraw old-chosen org.example.App\n" in portal.log ());
    assert_false (FileUtils.test (Path.build_filename (journal, "old-export"), FileTest.EXISTS));
    assert_false (FileUtils.test (Path.build_filename (journal, "old-chosen"), FileTest.EXISTS));
}

public int main (string[] args) {
    try {
        root = DirUtils.make_tmp ("contractor-test-XXXXXX");
    } catch (FileError e) {
        error (e.message);
    }
    bin = Path.build_filename (root, "bin");
    // Nothing of the person's own is read or written; this has to be set before GLib looks
    Environment.set_variable ("HOME", Path.build_filename (root, "home"), true);
    Environment.set_variable ("XDG_DATA_HOME", Path.build_filename (root, "home", "data"), true);
    Environment.set_variable ("XDG_DATA_DIRS", Path.build_filename (root, "system"), true);
    Environment.set_variable ("XDG_RUNTIME_DIR", Path.build_filename (root, "run"), true);
    Environment.set_variable ("PATH", "%s:%s".printf (bin, Environment.get_variable ("PATH")), true);

    Test.init (ref args);
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);
    if (Environment.get_variable ("DBUS_SESSION_BUS_ADDRESS") == null) {
        return 77;
    }
    DirUtils.create_with_parents (Path.build_filename (root, "home"), 0700);
    Contractor.Translations.init ();

    script ("mailer", "printf '%%s|' \"$@\" > '%s/mail.log'; echo >> '%s/mail.log'".printf (root, root));
    var user = Path.build_filename (root, "home", "data", "contractor");
    var system = Path.build_filename (root, "system", "contractor");
    put (user + "/mail.contract", contract ("Mail", "text/plain;image/png;", "mailer %F", "X-Oculus-SortOrder=-1\n"));
    put (user + "/copy.contract",
           contract ("Copy", "text/plain;", "true %F", "Submenu=Files\nX-Oculus-Location=home\n"));
    put (user + "/small.contract", contract ("Shrink", "text/plain;", "true %F", "MaxFileSize=1000\n"));
    put (user + "/empty.contract", contract ("", "text/plain;", "true"));
    put (user + "/noexec.contract", "[Contractor Entry]\nName=Broken\nMimeType=text/plain;\n");
    put (user + "/notes.txt", contract ("Not a contract", "text/plain;", "true"));
    // The person's own comes first: the system's one of the same name is not added
    put (system + "/mail.contract", contract ("Other Mail", "text/plain;", "false"));
    put (system + "/system.contract", contract ("Zoom", "image/png;", "true %F"));

    portal = new FakePortal ();
    portal.mount = Path.build_filename (root, "mount");
    try {
        var connection = Bus.get_sync (BusType.SESSION);
        connection.register_object ("/org/freedesktop/portal/documents", portal);
    } catch (Error e) {
        error (e.message);
    }
    var owned_name = false;
    Bus.own_name (BusType.SESSION, "org.freedesktop.portal.Documents", BusNameOwnerFlags.NONE, null,
                  () => owned_name = true, () => error ("the name was lost"));
    wait_for (() => owned_name);

    Test.add_func ("/service/queries", queries);
    Test.add_func ("/service/duplicates", duplicates);
    Test.add_func ("/service/plain-launch", plain_launch);
    Test.add_func ("/service/reload", reload);
    Test.add_func ("/launch/granted", granted_launch);
    Test.add_func ("/launch/output-folder", output_folder_launch);
    Test.add_func ("/launch/leftovers", leftovers);
    return Test.run ();
}
