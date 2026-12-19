/*
 * Copyright 2026 Oculus Desktop
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/**
 * The new folder a contract with X-Oculus-OutputFolder writes into, made beside the file it was run on.
 */
namespace Contractor.OutputFolder {
    private const string[] COMPRESSED_TAR = {
        ".tar.gz", ".tar.bz2", ".tar.bz3", ".tar.xz", ".tar.zst", ".tar.lz", ".tar.lzma", ".tar.lz4", ".tar.lzo",
        ".tar.br", ".tar.lrz", ".tar.rz", ".tar.z"
    };

    /**
     * The file's name without its whole archive extension, including compound (.tar.xz) and
     * multi-volume (.7z.001, .part1.rar) ones.
     */
    public string name_for (string basename) {
        string name = basename;
        bool numbered_volume = false;

        try {
            var volume = new Regex ("\\.[0-9]{3}$");
            numbered_volume = volume.match (name);
            if (numbered_volume) {
                name = volume.replace (name, -1, 0, "");
            }

            var lower = name.down ();
            foreach (unowned var suffix in COMPRESSED_TAR) {
                if (lower.has_suffix (suffix)) {
                    return fallback (name.substring (0, name.length - suffix.length), basename);
                }
            }

            var dot = name.last_index_of_char ('.');
            if (dot > 0) {
                name = name.substring (0, dot);
            }

            name = new Regex ("\\.part[0-9]+$", RegexCompileFlags.CASELESS).replace (name, -1, 0, "");
        } catch (RegexError e) {
            critical (e.message);
        }

        return fallback (name, basename);
    }

    // Never empty, hidden-only or a path step
    private string fallback (string name, string basename) {
        if (name == "" || name == "." || name == "..") {
            return basename + " files";
        }

        return name;
    }

    /**
     * Creates the folder in @parent, never reusing an existing name: the next one is "name (2)".
     */
    public File create (File parent, string name) throws Error {
        for (int i = 1; ; i++) {
            var folder = parent.get_child (i == 1 ? name : "%s (%d)".printf (name, i));

            try {
                folder.make_directory ();
                return folder;
            } catch (IOError.EXISTS e) {
                continue;
            }
        }
    }

    /**
     * Tidies up after the app has exited. An empty folder is removed. If all it holds is a folder named as the
     * archive, that one takes its place, so there is no "photos/photos".
     *
     * The app chose what is in there, so nothing here follows a link.
     */
    public void finish (File folder, string name) {
        try {
            string? only = null;
            var count = 0;
            var only_is_folder = false;

            var children = folder.enumerate_children (
                FileAttribute.STANDARD_NAME + "," + FileAttribute.STANDARD_TYPE, FileQueryInfoFlags.NOFOLLOW_SYMLINKS
            );
            while (count < 2) {
                var info = children.next_file ();
                if (info == null) {
                    break;
                }

                count++;
                only = info.get_name ();
                only_is_folder = info.get_file_type () == FileType.DIRECTORY;
            }

            if (count == 0) {
                folder.delete ();
            } else if (count == 1 && only_is_folder && only == name) {
                var parent = folder.get_parent ();
                var aside = parent.get_child (".contractor-%s".printf (Uuid.string_random ()));
                folder.get_child (only).move (aside, FileCopyFlags.NOFOLLOW_SYMLINKS | FileCopyFlags.NO_FALLBACK_FOR_MOVE);
                folder.delete ();
                aside.move (folder, FileCopyFlags.NOFOLLOW_SYMLINKS | FileCopyFlags.NO_FALLBACK_FOR_MOVE);
            }
        } catch (Error e) {
            warning ("Could not tidy up '%s': %s", folder.get_path (), e.message);
        }
    }
}
