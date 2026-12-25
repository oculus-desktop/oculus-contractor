project(
    'contractor',
    'vala', 'c',
    version: '27.0'
)

i18n = import('i18n')
add_global_arguments('-DGETTEXT_PACKAGE="@0@"'.format(meson.project_name()), language:'c')

prefix = get_option('prefix')
datadir = join_paths(prefix, get_option('datadir'))
libexecdir = join_paths(prefix, get_option('libexecdir'))

subdir('src')
subdir('data')
# Defined here: valac cannot compile sources from above the directory that builds them
test('contracts', executable(
    'contract-tests',
    'tests/ContractTest.vala',
    'tests/Contract.vala',
    'src/ContractSorter.vala',
    'src/ExecLine.vala',
    'src/LocationMatcher.vala',
    'src/MimeTypeManager.vala',
    'src/OutputFolder.vala',
    'src/String.vala',
    dependencies: [dependency('gee-0.8'), dependency('gio-2.0'), meson.get_compiler('vala').find_library('posix')],
    c_args: '-D_GNU_SOURCE'
))

# The service itself and its launches, against a fake document portal. Each run gets a bus of its own.
service_tests = executable(
    'service-tests',
    'tests/ServiceTest.vala',
    'src/Contract.vala',
    'src/ContractDirectory.vala',
    'src/ContractFile.vala',
    'src/ContractKeyFile.vala',
    'src/ContractMatcher.vala',
    'src/ContractSorter.vala',
    'src/ContractSource.vala',
    'src/DBusService.vala',
    'src/DocumentPortal.vala',
    'src/ExecLine.vala',
    'src/FileEnumerator.vala',
    'src/FileService.vala',
    'src/GenericContract.vala',
    'src/GrantedLaunch.vala',
    'src/LocationMatcher.vala',
    'src/MimeTypeManager.vala',
    'src/OutputFolder.vala',
    'src/String.vala',
    'src/Translations.vala',
    dependencies: [
        dependency('gee-0.8'),
        dependency('gio-2.0'),
        dependency('gio-unix-2.0'),
        meson.get_compiler('vala').find_library('posix'),
    ],
    c_args: '-D_GNU_SOURCE',
    build_by_default: false,
)
dbus_run_session = find_program('dbus-run-session', required: false)
if dbus_run_session.found()
    test('service', dbus_run_session, args: ['--', service_tests], timeout: 60)
endif
