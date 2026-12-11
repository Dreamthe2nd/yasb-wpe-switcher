pragma Singleton

import QtQuick

QtObject {
    property var instances: ({})

    function register(screenName: string, widget: var) {
        const next = Object.assign({}, instances)
        next[screenName] = widget
        instances = next
    }

    function toggle(screenName: string) {
        const target = instances[screenName] ?? Object.values(instances)[0]
        if (target && typeof target.toggle === "function")
            target.toggle()
    }
}
