import Foundation

/// Models of the screens that load their own data, owned by the app shell for the life of the
/// window. Switching screens rebuilds the views, so a model owned by its view would lose its
/// results and any scan in progress.
@MainActor
struct ScreenModels {
    let apps: AppsViewModel
    let cliPrograms: CLIProgramsViewModel
    let emulators: EmulatorsViewModel
    let projects: ProjectActivityViewModel

    init(permissionHandler: any StoragePermissionHandling, emulatorService: any EmulatorsServicing) {
        apps = AppsViewModel(permissionHandler: permissionHandler)
        cliPrograms = CLIProgramsViewModel(permissionHandler: permissionHandler)
        emulators = EmulatorsViewModel(service: emulatorService, permissionHandler: permissionHandler)
        projects = ProjectActivityViewModel(
            scanner: ProjectActivityScanner(permissionHandler: permissionHandler),
            permissionHandler: permissionHandler
        )
    }
}
