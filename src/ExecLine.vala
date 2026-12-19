/*
 * Copyright 2026 Oculus Desktop
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

namespace Contractor.ExecLine {
    /**
     * The document an app's "X-Oculus-Release=<id>" output line gives back, or null for any other line.
     */
    public string? released_document (string line) {
        if (!Regex.match_simple ("^X-Oculus-Release=[A-Za-z0-9_-]+$", line)) {
            return null;
        }

        return line.substring (line.index_of_char ('=') + 1);
    }

    /**
     * Splits an Exec line into arguments, putting @paths where its file field codes are.
     */
    public string[] expand (string exec, string[] paths) throws ShellError {
        string[] argv = {};
        string[] parsed;
        Shell.parse_argv (exec, out parsed);

        foreach (unowned var argument in parsed) {
            switch (argument) {
                case "%F":
                case "%U":
                    foreach (unowned var path in paths) {
                        argv += path;
                    }
                    break;
                case "%f":
                case "%u":
                    if (paths.length > 0) {
                        argv += paths[0];
                    }
                    break;
                default:
                    if (argument.length == 2 && argument[0] == '%' && argument[1] != '%') {
                        break; // %i, %c, %k and the deprecated ones
                    }

                    argv += argument.replace ("%%", "%");
                    break;
            }
        }

        return argv;
    }
}
