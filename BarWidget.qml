import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "FaceModel.js" as FaceModel
import "SettingsModel.js" as SettingsModel

// A small icon beside the bar's indicators that opens the lock screen's
// settings. It reads and writes the same shell.json entries the lock does;
// the lock service itself stays out of reach of bar code.
BarWidget {
  id: root
  moduleName: "ivancorrea.chromeos-lock"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  readonly property string homeDir: Quickshell.env("HOME") || ""

  // Settings from shell.json: the plugins list entry, then the bar entry.
  property var options: ({})
  readonly property bool weatherOn: options.weather !== false
  readonly property bool keepScreenOnACOn: options.keepScreenOnAC !== false
  readonly property bool faceOn: options.faceUnlock === true
  readonly property var trustedNetworks: FaceModel.normalizeTrustedNetworks(options.faceTrustedNetworks)

  // What Facelock and the network look like, checked each time the card opens.
  property bool probed: false
  property bool facelockInstalled: false
  property bool facelockSetUp: false
  property bool daemonEnabled: false
  property bool faceEnrolled: false
  property bool facePam: false
  property bool infrared: true
  property real threshold: FaceModel.DEFAULT_THRESHOLD
  // true, false, or null when the probe could not list camera formats.
  property var irCamera: null
  property var currentMacs: []
  property string currentName: ""
  readonly property var setupSteps: FaceModel.setupSteps({
    installed: facelockInstalled, setupDone: facelockSetUp, daemonEnabled: daemonEnabled,
    requireIr: infrared, irCamera: irCamera, enrolled: faceEnrolled, pam: facePam
  })
  readonly property bool faceReady: FaceModel.setupComplete(setupSteps)
  readonly property bool currentTrusted: FaceModel.isTrusted(currentMacs, trustedNetworks)
  readonly property bool canAddNetwork: currentMacs.length > 0 && !currentTrusted
    && trustedNetworks.length < FaceModel.MAX_TRUSTED_NETWORKS

  property bool popupOpen: false
  function close() { popupOpen = false }

  readonly property string faceSetupMessage: probed ? "" : strings.t("settings.faceChecking")

  // The setup assistant. Steps that need root go through pkexec, so the
  // system's own password dialog asks, never this card. Each script is a
  // fixed string: nothing from settings, the network or the probe reaches it.
  property string runningStep: ""
  property string stepMessage: ""
  property string stepMessageId: ""
  property bool waitingForInstall: false

  readonly property string preparePlan: "exec facelock setup --non-interactive --no-pam --systemd --no-enroll"
  readonly property string cameraPlan: "set -e\n"
    + "f=/etc/facelock/config.toml\n"
    + "sed -i -E '/^\\[security\\]/,/^\\[/ s/^[[:space:]]*#?[[:space:]]*require_ir[[:space:]]*=.*/require_ir = false/' \"$f\"\n"
    + "grep -Eq '^require_ir = false$' \"$f\" || { echo 'No require_ir setting under [security] in '\"$f\" >&2; exit 3; }\n"
  readonly property string thresholdPlan: "sed -i -E '/^\\[recognition\\]/,/^\\[/ s/^[[:space:]]*#?[[:space:]]*threshold[[:space:]]*=.*/threshold = 0.85/' \"$f\"\n"
  readonly property string restartPlan: "systemctl try-restart facelock-daemon\n"
  // pkexec names the calling user in PKEXEC_UID.
  readonly property string enrollPlan: "exec facelock enroll --user \"$(id -nu \"$PKEXEC_UID\")\" --skip-setup-check"
  readonly property string pamPlan: "set -e\n"
    + "f=/etc/pam.d/omarchy-lock-face\n"
    + "if [ ! -e \"$f\" ]; then\n"
    + "  umask 022\n"
    + "  printf '%s\\n' '#%PAM-1.0' 'auth       required                    pam_deny.so' 'account    include                     system-local-login' > \"$f\"\n"
    + "fi\n"
    + "exec facelock pam add --service omarchy-lock-face --no-confirm"

  function stepScript(id) {
    if (id === "prepare") return preparePlan
    if (id === "camera")
      return cameraPlan + (threshold < FaceModel.RGB_THRESHOLD ? thresholdPlan : "") + restartPlan
    if (id === "enroll") return enrollPlan
    if (id === "pam") return pamPlan
    return ""
  }

  function runStep(id) {
    if (runningStep !== "" || stepProc.running) return
    stepMessage = ""
    stepMessageId = ""
    if (id === "install") {
      waitingForInstall = true
      if (root.bar) root.bar.run("omarchy-launch-floating-terminal-with-presentation yay -S --needed facelock-bin")
      return
    }
    var script = stepScript(id)
    if (script === "") return
    runningStep = id
    stepProc.command = ["pkexec", "/usr/bin/sh", "-c", script, "omarchy-lock-face-setup"]
    stepProc.running = true
  }

  function finishStep(code) {
    var id = runningStep
    runningStep = ""
    if (code !== 0) {
      stepMessageId = id
      // pkexec: 126 is a dismissed dialog, 127 no authorization.
      if (code === 126 || code === 127) {
        stepMessage = strings.t("setup.canceled")
      } else {
        var detail = FaceModel.lastLine(stepErr.text) || FaceModel.lastLine(stepOut.text)
        stepMessage = detail.length > 0 ? strings.t("setup.failed").arg(detail)
          : strings.t("setup.failedCode").arg(code)
      }
    }
    if (!probeProc.running) probeProc.running = true
  }

  function stepTitle(id) { return strings.t("setup." + id + ".title") }
  function stepDescription(id) {
    if (id === "install" && waitingForInstall && !facelockInstalled) return strings.t("setup.install.waiting")
    if (id === "camera" && irCamera === null) return strings.t("setup.camera.unknown")
    if (id === "enroll" && runningStep === "enroll") return strings.t("setup.enroll.running")
    return strings.t("setup." + id + ".description")
  }

  readonly property string currentNetworkMessage: {
    if (currentMacs.length === 0) return strings.t("settings.currentNone")
    return currentTrusted ? strings.t("settings.currentHome") : strings.t("settings.currentAway")
  }

  function saveOptions(changes) {
    var entry = {}
    for (var key in options) entry[key] = options[key]
    for (var change in changes) entry[change] = changes[change]
    // Applied here first so the card follows the click; the shell.json write
    // comes back through the file watch as the same values.
    options = entry
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function")
      root.bar.shell.updateEntryInline(root.moduleName, entry)
  }

  function addCurrentNetwork() {
    if (!canAddNetwork) return
    var list = trustedNetworks.slice()
    list.push({ mac: currentMacs[0], name: currentName })
    saveOptions({ faceTrustedNetworks: list })
  }

  function removeNetwork(mac) {
    var list = []
    for (var i = 0; i < trustedNetworks.length; i++)
      if (trustedNetworks[i].mac !== mac) list.push(trustedNetworks[i])
    saveOptions({ faceTrustedNetworks: list })
  }

  function applyProbe(text) {
    var parts = String(text || "").split("\n---\n")
    var flags = String(parts[0] || "").split("\n")
    facelockInstalled = flags.indexOf("installed") !== -1
    facelockSetUp = flags.indexOf("setup") !== -1
    daemonEnabled = flags.indexOf("daemon") !== -1
    faceEnrolled = flags.indexOf("enrolled") !== -1
    facePam = flags.indexOf("pam") !== -1
    irCamera = flags.indexOf("camknown") === -1 ? null : flags.indexOf("ircam") !== -1
    infrared = FaceModel.parseRequireIr(parts[1] || "")
    threshold = FaceModel.parseThreshold(parts[1] || "")
    if (facelockInstalled) waitingForInstall = false
    currentMacs = FaceModel.gatewayMacs(parts[2] || "", parts[3] || "")
    currentName = FaceModel.parseSsid(parts[4] || "")
    probed = true
  }

  onPopupOpenChanged: {
    if (popupOpen && !probeProc.running) probeProc.running = true
  }

  // The install runs in a terminal this card cannot watch: look again every
  // few seconds while the card is open, until Facelock shows up.
  Timer {
    interval: 3000
    repeat: true
    running: root.popupOpen && root.waitingForInstall && !root.facelockInstalled
    onTriggered: if (!probeProc.running) probeProc.running = true
  }

  Process {
    id: stepProc
    stdout: StdioCollector { id: stepOut; waitForEnd: true }
    stderr: StdioCollector { id: stepErr; waitForEnd: true }
    onExited: function(exitCode) { root.finishStep(exitCode) }
  }

  FileView {
    path: root.homeDir + "/.config/omarchy/shell.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      var next = SettingsModel.readSettings(text(), root.moduleName)
      if (next !== null) root.options = next
    }
  }

  Process {
    id: probeProc
    command: ["bash", "-c",
      "if command -v facelock >/dev/null 2>&1; then echo installed; facelock is-enrolled --quiet >/dev/null 2>&1 && echo enrolled; fi\n"
      + "test -e /etc/facelock/.setup-complete && echo setup\n"
      + "systemctl is-enabled --quiet facelock-daemon 2>/dev/null && echo daemon\n"
      // Listing formats does not stream, so the camera light stays off.
      + "if command -v v4l2-ctl >/dev/null 2>&1; then echo camknown\n"
      + "  for d in /dev/video*; do [ -c \"$d\" ] && v4l2-ctl -d \"$d\" --list-formats 2>/dev/null; done"
      + " | grep -Eq \"'(GREY|Y8|Y10|Y12|Y16) *'\" && echo ircam\n"
      + "fi\n"
      + "grep -Eqs '^[[:space:]]*auth[[:space:]]+[^[:space:]]+[[:space:]]+pam_facelock[.]so' /etc/pam.d/omarchy-lock-face && echo pam\n"
      + "printf '\\n---\\n'; head -c 65536 /etc/facelock/config.toml 2>/dev/null\n"
      + "printf '\\n---\\n'; ip -j route show default 2>/dev/null\n"
      + "printf '\\n---\\n'; ip -j neigh show 2>/dev/null\n"
      + "printf '\\n---\\n'; command -v iw >/dev/null 2>&1 && iw dev 2>/dev/null"]
    stdout: StdioCollector { id: probeOut; waitForEnd: true }
    onExited: root.applyProbe(probeOut.text)
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "\u{F0C7B}"
    tooltipText: strings.t("settings.tooltip")
    // Dim like the bar's inactive indicators until face unlock is on.
    dimmed: !root.faceOn
    useActiveColor: false
    horizontalMargin: 5
    verticalPadding: 5
    fixedWidth: root.vertical ? -1 : Style.bar.statusSlot
    fixedHeight: root.vertical ? Style.bar.statusSlot : -1
    onPressed: function(mouseButton) { root.popupOpen = !root.popupOpen }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(340))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(10)

      Text {
        textFormat: Text.PlainText
        text: strings.t("settings.title")
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.subtitle
        font.bold: true
      }

      Toggle {
        width: parent.width
        label: strings.t("settings.weather")
        description: strings.t("settings.weatherDescription")
        checked: root.weatherOn
        onClicked: root.saveOptions({ weather: !root.weatherOn })
      }

      Toggle {
        width: parent.width
        label: strings.t("settings.keepScreenOnAC")
        description: strings.t("settings.keepScreenOnACDescription")
        checked: root.keepScreenOnACOn
        onClicked: root.saveOptions({ keepScreenOnAC: !root.keepScreenOnACOn })
      }

      PanelSeparator { foreground: Commons.Color.popups.text }

      PanelSectionHeader {
        foreground: Commons.Color.popups.text
        text: strings.t("settings.faceSection")
      }

      Text {
        width: parent.width
        visible: text.length > 0
        textFormat: Text.PlainText
        wrapMode: Text.WordWrap
        text: root.faceSetupMessage
        color: Commons.Color.popups.text
        opacity: 0.75
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
      }

      Column {
        id: setupColumn
        width: parent.width
        spacing: Style.space(8)
        visible: root.probed && !root.faceReady

        Text {
          width: parent.width
          textFormat: Text.PlainText
          wrapMode: Text.WordWrap
          text: strings.t("setup.intro")
          color: Commons.Color.popups.text
          opacity: 0.75
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }

        Repeater {
          model: root.setupSteps

          Item {
            id: stepRow
            required property var modelData
            required property int index
            readonly property bool upcoming: !modelData.done && !modelData.current
            width: setupColumn.width
            height: stepText.implicitHeight

            Text {
              id: stepMark
              width: Style.space(20)
              anchors.top: parent.top
              textFormat: Text.PlainText
              horizontalAlignment: Text.AlignHCenter
              // md-check_circle for a finished step, its number otherwise.
              text: stepRow.modelData.done ? "\u{F05E0}" : Commons.I18n.formatNumber(stepRow.index + 1)
              color: stepRow.modelData.done ? Commons.Color.accent : Commons.Color.popups.text
              opacity: stepRow.upcoming ? 0.45 : 1
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              font.bold: stepRow.modelData.current
            }

            Column {
              id: stepText
              anchors.left: stepMark.right
              anchors.leftMargin: Style.space(8)
              anchors.right: parent.right
              spacing: Style.space(4)
              opacity: stepRow.upcoming ? 0.45 : 1

              Text {
                width: parent.width
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                text: root.stepTitle(stepRow.modelData.id)
                color: Commons.Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.body
                font.bold: stepRow.modelData.current
              }

              Text {
                width: parent.width
                visible: stepRow.modelData.current
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                text: root.stepDescription(stepRow.modelData.id)
                color: Commons.Color.popups.text
                opacity: 0.75
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
              }

              Text {
                width: parent.width
                visible: stepRow.modelData.current && root.stepMessageId === stepRow.modelData.id
                  && root.stepMessage.length > 0
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                text: root.stepMessage
                color: Commons.Color.urgent
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
              }

              Button {
                visible: stepRow.modelData.current
                enabled: root.runningStep === ""
                opacity: enabled ? 1 : 0.6
                bordered: true
                text: root.runningStep === stepRow.modelData.id
                  ? strings.t("setup.running") : strings.t("setup." + stepRow.modelData.id + ".action")
                onClicked: root.runStep(stepRow.modelData.id)
              }
            }
          }
        }
      }

      Toggle {
        width: parent.width
        // Turning it off always works; turning it on needs Facelock ready.
        enabled: root.faceOn || (root.probed && root.faceReady)
        opacity: enabled ? 1 : 0.5
        label: strings.t("settings.faceUnlock")
        description: strings.t("settings.faceUnlockDescription")
        checked: root.faceOn
        onClicked: root.saveOptions({ faceUnlock: !root.faceOn })
      }

      Text {
        width: parent.width
        visible: root.probed && root.faceReady
        textFormat: Text.PlainText
        wrapMode: Text.WordWrap
        text: root.infrared ? strings.t("settings.cameraInfrared") : strings.t("settings.cameraRgb")
        color: Commons.Color.popups.text
        opacity: 0.75
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
      }

      Column {
        width: parent.width
        spacing: Style.space(6)
        visible: root.probed && root.faceReady && !root.infrared

        PanelSectionHeader {
          foreground: Commons.Color.popups.text
          text: strings.t("settings.homeNetworks")
        }

        Text {
          width: parent.width
          visible: root.trustedNetworks.length === 0
          textFormat: Text.PlainText
          wrapMode: Text.WordWrap
          text: strings.t("settings.noHomeNetworks")
          color: Commons.Color.popups.text
          opacity: 0.75
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }

        Repeater {
          model: root.trustedNetworks

          Item {
            required property var modelData
            width: parent.width
            height: Math.max(networkText.implicitHeight, removeButton.implicitHeight)

            Column {
              id: networkText
              anchors.left: parent.left
              anchors.right: removeButton.left
              anchors.rightMargin: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter

              Text {
                width: parent.width
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: modelData.name.length > 0 ? modelData.name : strings.t("settings.wired")
                color: Commons.Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.body
              }

              Text {
                width: parent.width
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: modelData.mac
                color: Commons.Color.popups.text
                opacity: 0.6
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
              }
            }

            Button {
              id: removeButton
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              bordered: true
              text: strings.t("settings.remove")
              onClicked: root.removeNetwork(modelData.mac)
            }
          }
        }

        Text {
          width: parent.width
          textFormat: Text.PlainText
          wrapMode: Text.WordWrap
          text: root.currentNetworkMessage
          color: Commons.Color.popups.text
          opacity: 0.75
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }

        Button {
          visible: root.canAddNetwork
          bordered: true
          text: strings.t("settings.addNetwork")
          onClicked: root.addCurrentNetwork()
        }
      }

      PanelSeparator { foreground: Commons.Color.popups.text }

      Button {
        bordered: true
        iconText: "\u{F033E}"
        text: strings.t("settings.preview")
        onClicked: {
          root.close()
          if (root.bar) root.bar.run("omarchy-shell lock preview")
        }
      }
    }
  }
}
