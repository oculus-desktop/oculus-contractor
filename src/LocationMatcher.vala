/*
 * Copyright 2026 Oculus Desktop
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* X-Oculus-Location: an action that only makes sense for items in certain places */
namespace Contractor.LocationMatcher {
    public const string HOME = "home";

    /*
     * Whether every one of `uris` is somewhere the contract's location takes. No location takes anything; a location
     * this version does not know takes nothing, as the action would not work there.
     */
    public bool accepts (string location, string[] uris, string home) {
        if (location == "") {
            return true;
        }
        if (location != HOME || uris.length == 0) {
            return false;
        }

        var root = Posix.realpath (home) ?? home;
        var trash = Path.build_filename (root, ".local", "share", "Trash");
        foreach (unowned var uri in uris) {
            var path = File.new_for_uri (uri).get_path ();
            if (path == null || !uri.has_prefix ("file:")) {
                return false;
            }
            var real = resolve (path);
            if (!real.has_prefix (root + "/") || real == trash || real.has_prefix (trash + "/")) {
                return false;
            }
        }
        return true;
    }

    /*
     * The folder an item is in with every link followed, so that /home and /var/home are one place. The item itself is
     * not followed: a link in the home folder is in the home folder.
     */
    private string resolve (string path) {
        var parent = Path.get_dirname (path);
        if (parent == path) {
            return path;
        }
        var real = Posix.realpath (parent);
        return Path.build_filename (real ?? parent, Path.get_basename (path));
    }
}
