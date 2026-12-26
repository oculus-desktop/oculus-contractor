/*
 * Copyright 2026 Oculus Desktop
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

private void folder_names () {
    string[,] cases = {
        { "photos.zip", "photos" },
        { "photos.tar.xz", "photos" },
        { "photos.TAR.GZ", "photos" },
        { "photos.tgz", "photos" },
        { "photos.7z.001", "photos" },
        { "photos.zip.001", "photos" },
        { "photos.part1.rar", "photos" },
        { "photos.part001.rar", "photos" },
        { "my.backup.tar.zst", "my.backup" },
        { "v1.2.zip", "v1.2" },
        { "noextension", "noextension" },
        { ".zip", ".zip" },
        { ".tar.gz", ".tar.gz files" },
        { "...zip", "...zip files" }
    };

    for (int i = 0; i < cases.length[0]; i++) {
        var name = Contractor.OutputFolder.name_for (cases[i, 0]);
        if (name != cases[i, 1]) {
            error ("%s gave '%s', not '%s'", cases[i, 0], name, cases[i, 1]);
        }
    }
}

/* rm -rf that removes a link rather than following it */
private void remove_tree (File file) {
    try {
        if (file.query_file_type (FileQueryInfoFlags.NOFOLLOW_SYMLINKS) == FileType.DIRECTORY) {
            var children = file.enumerate_children ("standard::name", FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
            FileInfo? info;
            while ((info = children.next_file ()) != null) {
                remove_tree (file.get_child (info.get_name ()));
            }
        }
        file.delete ();
    } catch (Error e) {
        error (e.message);
    }
}

private delegate void FolderTest (File folder);

/* A case that works in a temporary folder of its own */
private class FolderCase {
    private FolderTest body;
    private File folder;

    public FolderCase (FolderTest body) {
        this.body = body;
    }

    public void set_up (void* fixture) {
        folder = temporary ();
    }

    public void run (void* fixture) {
        body (folder);
    }

    public void tear_down (void* fixture) {
        remove_tree (folder);
    }
}

private File temporary () {
    try {
        return File.new_for_path (DirUtils.make_tmp ("contractor-test-XXXXXX"));
    } catch (FileError e) {
        error (e.message);
    }
}

private void output_folders (File parent) {
    try {

        var first = Contractor.OutputFolder.create (parent, "photos");
        var second = Contractor.OutputFolder.create (parent, "photos");
        assert_cmpstr (first.get_basename (), CompareOperator.EQ, "photos");
        assert_cmpstr (second.get_basename (), CompareOperator.EQ, "photos (2)");

        // Nothing extracted: the folder goes
        Contractor.OutputFolder.finish (second, "photos");
        assert_false (second.query_exists ());

        // photos/photos/a becomes photos/a
        first.get_child ("photos").make_directory ();
        first.get_child ("photos").get_child ("a").create (FileCreateFlags.NONE);
        Contractor.OutputFolder.finish (first, "photos");
        assert_true (first.get_child ("a").query_exists ());
        assert_false (first.get_child ("photos").query_exists ());

        // Another single folder stays where it is
        var third = Contractor.OutputFolder.create (parent, "music");
        third.get_child ("album").make_directory ();
        Contractor.OutputFolder.finish (third, "music");
        assert_true (third.get_child ("album").query_exists ());

        // A link named as the archive is not followed
        var fourth = Contractor.OutputFolder.create (parent, "link");
        fourth.get_child ("link").make_symbolic_link (first.get_path ());
        Contractor.OutputFolder.finish (fourth, "link");
        assert_true (first.get_child ("a").query_exists ());
        assert_true (fourth.get_child ("link").query_file_type (FileQueryInfoFlags.NOFOLLOW_SYMLINKS) == FileType.SYMBOLIC_LINK);
    } catch (Error e) {
        error (e.message);
    }
}

private void exec_lines () {
    try {
        var argv = Contractor.ExecLine.expand (
            "flatpak run --command=app org.example --extract '%F' 100%% %i", { "/a b", "/c" }
        );
        assert_cmpstr (string.joinv ("|", argv), CompareOperator.EQ,
                       "flatpak|run|--command=app|org.example|--extract|/a b|/c|100%");
    } catch (ShellError e) {
        error (e.message);
    }
}

private void mime_types () {
    try {
        var zip = new Contractor.MimeTypeManager ({ "application/zip" });
        var exact = new Contractor.MimeTypeManager ({ "application/zip" }, true);
        var docx = "application/vnd.openxmlformats-officedocument.wordprocessingml.document";

        assert_true (exact.is_type_supported ("application/zip"));
        assert_false (exact.is_type_supported (docx));
        if (ContentType.is_a (docx, "application/zip")) {
            assert_true (zip.is_type_supported (docx));
        }
    } catch (Error e) {
        error (e.message);
    }
}

private void released_documents () {
    assert_true (Contractor.ExecLine.released_document ("X-Oculus-Release=aZ0_-9") == "aZ0_-9");
    assert_true (Contractor.ExecLine.released_document ("X-Oculus-Release=../x") == null);
    assert_true (Contractor.ExecLine.released_document ("X-Oculus-Release=") == null);
    assert_true (Contractor.ExecLine.released_document ("hello") == null);
}

private void sorting () {
    var zip = new Contractor.Contract ("Zip", 1);
    var other = new Contractor.Contract ("Other…", 5);
    var seven = new Contractor.Contract ("7z", 4);

    assert_true (Contractor.ContractSorter.compare_func (zip, seven) < 0);
    assert_true (Contractor.ContractSorter.compare_func (seven, other) < 0);
    assert_true (Contractor.ContractSorter.compare_func (
        new Contractor.Contract ("A", 0), new Contractor.Contract ("B", 0)) < 0);
}

private void locations (File parent) {
    var root = parent.get_path ();
    var home = Path.build_filename (root, "var", "me");
    DirUtils.create_with_parents (Path.build_filename (home, ".local", "share", "Trash"), 0700);
    // The home folder reached by another name, as /home is for /var/home
    FileUtils.symlink (Path.build_filename (root, "var"), Path.build_filename (root, "home"));
    var other = Path.build_filename (root, "home", "me");

    var inside = "file://" + home + "/a%20b.txt";
    var linked = "file://" + other + "/doc";
    var cases = new HashTable<string, bool> (str_hash, str_equal);
    cases[inside] = true;
    cases[linked] = true;
    cases["file://" + home] = false;
    cases["file://" + home + "-else/x"] = false;
    cases["file:///etc/passwd"] = false;
    cases["file://" + home + "/.local/share/Trash/files/x"] = false;
    cases["trash:///x"] = false;
    cases["smb://server/share/x"] = false;
    cases.foreach ((uri, expected) => {
        if (Contractor.LocationMatcher.accepts ("home", { uri }, home) != expected) {
            error ("%s should give %s", uri, expected.to_string ());
        }
    });

    assert_true (Contractor.LocationMatcher.accepts ("home", { inside, linked }, home));
    assert_false (Contractor.LocationMatcher.accepts ("home", { inside, "file:///etc/passwd" }, home));
    assert_false (Contractor.LocationMatcher.accepts ("home", {}, home));
    assert_true (Contractor.LocationMatcher.accepts ("", { "trash:///x" }, home));
    assert_false (Contractor.LocationMatcher.accepts ("somewhere-new", { inside }, home));
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/output-folder/names", folder_names);
    var create = new FolderCase (output_folders);
    var output_suite = new TestSuite ("output-folder");
    output_suite.add (new TestCase ("create-and-finish", create.set_up, create.run, create.tear_down));
    TestSuite.get_root ().add_suite ((owned) output_suite);
    Test.add_func ("/exec-line", exec_lines);
    Test.add_func ("/mime-types", mime_types);
    Test.add_func ("/released-documents", released_documents);
    Test.add_func ("/sorting", sorting);
    var matched = new FolderCase (locations);
    TestSuite.get_root ().add (new TestCase ("locations", matched.set_up, matched.run, matched.tear_down));
    return Test.run ();
}
