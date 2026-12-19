/*
 * Copyright 2026 Oculus Desktop
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/**
 * Runs a Flatpak app's contract with X-Oculus-Grant: the app is given exactly the selected files (read only) for as
 * long as it runs. With X-Oculus-OutputFolder it also gets a new, empty folder beside the file to write into, passed
 * as the last argument, and is run once for each file.
 *
 * What the app's own file choosers gave it during the launch is taken back too: the app reports each such document on
 * its standard output, as it cannot give them back itself.
 */
namespace Contractor.GrantedLaunch {
    /* Grants that are live, so a Contractor that died can clean them up when it starts again */
    private string journal_dir () {
        return Path.build_filename (Environment.get_user_runtime_dir (), "contractor-grants");
    }

    public async void revoke_leftovers () {
        try {
            var portal = new DocumentPortal ();
            var directory = File.new_for_path (journal_dir ());
            var children = directory.enumerate_children (FileAttribute.STANDARD_NAME, FileQueryInfoFlags.NONE);
            FileInfo? info;
            while ((info = children.next_file ()) != null) {
                string app_id;
                FileUtils.get_contents (Path.build_filename (journal_dir (), info.get_name ()), out app_id);
                if (app_id == "") {
                    yield portal.revoke (info.get_name ());
                } else {
                    yield portal.withdraw (info.get_name (), app_id);
                }

                directory.get_child (info.get_name ()).delete ();
            }
        } catch (IOError.NOT_FOUND e) {
            // Nothing was ever granted
        } catch (Error e) {
            warning ("Could not revoke old grants: %s", e.message);
        }
    }

    /* @app_id is for a document that is only to be withdrawn from the app, not deleted */
    private void record (string doc_id, string app_id = "") {
        DirUtils.create_with_parents (journal_dir (), 0700);
        try {
            FileUtils.set_contents (Path.build_filename (journal_dir (), doc_id), app_id);
        } catch (FileError e) {
            warning (e.message);
        }
    }

    private void forget (string doc_id) {
        FileUtils.unlink (Path.build_filename (journal_dir (), doc_id));
    }

    public async void launch (string app_id, string exec, bool output_folder, owned File[] files) throws Error {
        if (!output_folder) {
            yield run (app_id, exec, files, null);
            return;
        }

        var pending = files.length;
        foreach (var file in files) {
            run.begin (app_id, exec, { file }, file, (obj, res) => {
                try {
                    run.end (res);
                } catch (Error e) {
                    warning ("Could not run %s: %s", app_id, e.message);
                }

                if (--pending == 0) {
                    launch.callback ();
                }
            });
        }

        yield;
    }

    private async void run (string app_id, string exec, owned File[] files, File? beside) throws Error {
        var portal = new DocumentPortal ();
        string[] doc_ids = {};
        string[] paths = {};
        string[] chosen_ids = {};
        File? folder = null;
        string folder_name = "";

        try {
            foreach (var file in files) {
                var path = file.get_path ();
                if (path == null) {
                    throw new IOError.NOT_SUPPORTED ("'%s' has no local path", file.get_uri ());
                }

                string doc_id;
                paths += yield portal.grant (app_id, path, false, out doc_id);
                doc_ids += doc_id;
                record (doc_id);
            }

            string[] extra = {};
            if (beside != null && beside.get_parent () != null) {
                folder_name = OutputFolder.name_for (beside.get_basename ());
                try {
                    folder = OutputFolder.create (beside.get_parent (), folder_name);
                    string doc_id;
                    extra += yield portal.grant (app_id, folder.get_path (), true, out doc_id);
                    doc_ids += doc_id;
                    record (doc_id);
                } catch (Error e) {
                    // A read-only place: the app gets no folder and asks where to put the files
                    warning ("No output folder beside '%s': %s", beside.get_path (), e.message);
                }
            }

            var argv = ExecLine.expand (exec, paths);
            foreach (unowned var argument in extra) {
                argv += argument;
            }

            // Anything the app had before is not from this launch, whatever it says
            var before = yield portal.list (app_id);

            var process = new Subprocess.newv (argv, SubprocessFlags.STDOUT_PIPE);
            var output = new DataInputStream (process.get_stdout_pipe ());
            string? line;
            while ((line = yield output.read_line_async ()) != null) {
                var doc_id = ExecLine.released_document (line);
                if (doc_id != null && !before.contains (doc_id)) {
                    chosen_ids += doc_id;
                    record (doc_id, app_id);
                }
            }

            yield process.wait_async ();
        } finally {
            foreach (unowned var doc_id in chosen_ids) {
                yield portal.withdraw (doc_id, app_id);
                forget (doc_id);
            }

            foreach (unowned var doc_id in doc_ids) {
                yield portal.revoke (doc_id);
                forget (doc_id);
            }

            if (folder != null) {
                OutputFolder.finish (folder, folder_name);
            }
        }
    }
}
