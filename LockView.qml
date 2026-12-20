import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Services.UPower
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "WeatherModel.js" as WeatherModel

// ChromeOS-style lock.
// Ambient: sharp wallpaper, big clock + weather bottom-left, now playing
// top-right, shut down + battery bottom-right.
// Active (mouse/keyboard): wallpaper blurs, avatar + pill password field fade in;
// back to ambient after a stretch with no activity and an empty field.
Item {
  id: root

  property string backgroundPath: ""
  property string videoPosterPath: ""
  property int backgroundVersion: 0
  property string userName: ""
  property bool fingerprintConfigured: false
  property bool fingerprintUnavailable: false
  property bool authenticatingPassword: false
  property string failureMessage: ""
  property int failedAttempts: 0
  property bool inputEnabled: true
  property bool loadBackground: true
  property string passwordText: ""
  property bool syncingPasswordText: false
  // Fetches current conditions from Open-Meteo every 15 minutes and on lock.
  // Turned off with "weather": false on the plugin's entry in shell.json.
  property bool weatherEnabled: true
  // Face unlock: "" (nothing to say), "validating", "failed", "attempts",
  // "slept" or "away". See Service.qml.
  property string faceStatus: ""
  property bool faceInfrared: true
  // One face check per reveal of the password field, started by a key.
  property bool faceAskedThisReveal: false

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  readonly property string faceMessage: {
    switch (faceStatus) {
      case "validating": return strings.t("face.validating")
      case "failed": return strings.t("face.failed")
      case "attempts": return strings.t("face.attempts")
      case "slept": return strings.t("face.slept")
      case "away": return strings.t("face.away")
    }
    return ""
  }
  // While validating the message stays up; the others give way to typing.
  readonly property bool showFaceMessage: faceMessage.length > 0 && (faceStatus === "validating" || passwordText.length === 0)

  readonly property string placeholderText: Commons.I18n.t("lock.enterPassword")
  readonly property string displayName: userName.length > 0 ? userName.charAt(0).toUpperCase() + userName.slice(1) : ""
  readonly property string homeDir: Quickshell.env("HOME") || ""
  readonly property string facePath: homeDir + "/.face"
  readonly property var uiLocale: Qt.locale(Commons.I18n.formatLocale)

  readonly property int avatarSize: 160
  readonly property int fieldWidth: 300
  readonly property int fieldHeight: 46
  readonly property int fieldFontSize: 15
  readonly property int passwordDotFontSize: 15
  readonly property int passwordDotLetterSpacing: 3
  readonly property int shelfHeight: 40
  readonly property int edgeMargin: 28
  readonly property int idleTimeoutMs: 20000
  readonly property color glass: Qt.rgba(1, 1, 1, 0.16)
  readonly property color glassHover: Qt.rgba(1, 1, 1, 0.26)
  readonly property color glassText: "#ffffff"
  readonly property color glassTextDim: Qt.rgba(1, 1, 1, 0.75)
  readonly property color errorColor: Commons.Color.lock.textError

  readonly property real fingerprintReserve: fingerprintConfigured ? Math.round(fingerprintIcon.implicitWidth + 10) : 0
  readonly property real passwordDotScale: dotMetrics.advanceWidth > 0
    ? Math.min(1, (passwordInput.width - 4) / dotMetrics.advanceWidth)
    : 1
  readonly property bool showPasswordCursor: inputEnabled && !authenticatingPassword && failureMessage.length === 0
  readonly property bool errorState: failureMessage.length > 0

  // Active (password) mode vs ambient mode.
  property bool recentActivity: false
  // Ignore input for a moment after locking (the lock shortcut's own keys,
  // the synthetic pointer event when the surface appears under the cursor).
  property bool activityArmed: false
  property real pointerStartX: NaN
  property real pointerStartY: NaN
  readonly property bool podShown: recentActivity || passwordText.length > 0 || authenticatingPassword || errorState || faceStatus === "validating"

  readonly property bool video: Util.isVideoPath(root.backgroundPath)

  // ---- Battery ----
  readonly property int batteryPercent: {
    var d = UPower.displayDevice
    if (!d || !d.isPresent) return -1
    return Math.round(Number(d.percentage || 0) * 100)
  }
  readonly property bool charging: UPower.displayDevice && UPower.displayDevice.state === UPowerDeviceState.Charging

  // ---- Now playing ----
  readonly property var activePlayer: {
    var list = Mpris.players.values
    for (var i = 0; i < list.length; i++) {
      var p = list[i]
      if (p && p.trackTitle && p.playbackState === MprisPlaybackState.Playing) return p
    }
    return null
  }
  readonly property string nowPlaying: {
    if (!activePlayer) return ""
    var title = String(activePlayer.trackTitle || "").slice(0, 120)
    var artist = String(activePlayer.trackArtist || "").slice(0, 120)
    return artist.length > 0 ? title + "  •  " + artist : title
  }

  // ---- Weather (same Open-Meteo source and location as Omarchy's weather widget) ----
  property var weatherLocation: ({ name: "", latitude: null, longitude: null })
  property string weatherTemp: ""
  property string weatherIcon: ""
  readonly property bool useImperial: WeatherModel.shouldUseImperial("", Qt.locale().name, "")

  signal submitPassword(string password)
  signal passwordTextEdited(string password)
  signal clearFailureRequested()
  signal wakeRequested()
  signal faceRequested()
  signal faceStatusClearRequested()

  // A key, not the pointer, turns the camera on: a bumped mouse shows the
  // password field without it.
  function noteKeyForFace() {
    if (!inputEnabled || !activityArmed || faceAskedThisReveal) return
    faceAskedThisReveal = true
    root.faceRequested()
  }

  onPodShownChanged: {
    if (podShown) return
    faceAskedThisReveal = false
    // Clearing the status feeds back into podShown: do it after this change.
    Qt.callLater(clearHiddenFaceStatus)
  }

  // A face check can outlast the activity window: keep the field and its
  // answer on screen for a full window once the check starts or ends.
  onFaceStatusChanged: {
    if (faceStatus === "" || !inputEnabled || !activityArmed) return
    recentActivity = true
    idleTimer.restart()
  }

  function clearHiddenFaceStatus() {
    if (!podShown) root.faceStatusClearRequested()
  }

  function resetAmbient() {
    recentActivity = false
    activityArmed = false
    pointerStartX = NaN
    pointerStartY = NaN
    armTimer.restart()
  }

  function pointerMoved(x, y) {
    root.wakeRequested()
    if (isNaN(pointerStartX)) {
      pointerStartX = x
      pointerStartY = y
      return
    }
    if (Math.abs(x - pointerStartX) + Math.abs(y - pointerStartY) > 6) noteActivity()
  }

  function noteActivity() {
    if (!activityArmed) {
      root.wakeRequested()
      return
    }
    recentActivity = true
    idleTimer.restart()
    root.wakeRequested()
  }

  function forcePasswordFocus() {
    passwordInput.forceActiveFocus()
  }

  function clearPassword() {
    passwordTextEdited("")
  }

  function submitCurrent() {
    var submitted = root.passwordText
    root.passwordTextEdited("")
    if (submitted.length > 0) root.submitPassword(submitted)
    // Enter on an empty field looks for the face again.
    else if (inputEnabled) root.faceRequested()
  }

  function dropsAutoRepeat(key) {
    return key !== Qt.Key_Backspace && key !== Qt.Key_Delete
  }

  // Keypad keys seen with Num Lock off, mapped to the digit printed on them.
  function keypadDigit(event) {
    if (!(event.modifiers & Qt.KeypadModifier)) return ""
    switch (event.key) {
      case Qt.Key_Insert: return "0"
      case Qt.Key_End: return "1"
      case Qt.Key_Down: return "2"
      case Qt.Key_PageDown: return "3"
      case Qt.Key_Left: return "4"
      case Qt.Key_Clear: return "5"
      case Qt.Key_Right: return "6"
      case Qt.Key_Home: return "7"
      case Qt.Key_Up: return "8"
      case Qt.Key_PageUp: return "9"
    }
    return ""
  }

  function syncPasswordText() {
    if (passwordInput.text === passwordText) return
    syncingPasswordText = true
    passwordInput.text = passwordText
    syncingPasswordText = false
  }

  function restorePasswordFocus() {
    if (inputEnabled && passwordInput.enabled && !passwordInput.activeFocus) forcePasswordFocus()
  }

  function batteryIcon() {
    if (charging) return "󰂄"
    var p = batteryPercent
    if (p >= 95) return "󰁹"
    if (p >= 80) return "󰂂"
    if (p >= 60) return "󰂀"
    if (p >= 40) return "󰁾"
    if (p >= 20) return "󰁼"
    return "󰁺"
  }

  // weather.json is read only when a fetch is due, and at most 4 KiB of it:
  // a larger file is ignored.
  readonly property int weatherLocationMaxBytes: 4096

  function refreshWeather() {
    if (!weatherEnabled || locationProc.running || weatherProc.running) return
    locationProc.running = true
  }

  function applyWeatherLocation(raw) {
    var text = String(raw || "")
    weatherLocation = text.length > weatherLocationMaxBytes
      ? WeatherModel.parseLocationFile("")
      : WeatherModel.parseLocationFile(text)
    fetchWeather()
  }

  function fetchWeather() {
    var lat = parseFloat(String(weatherLocation.latitude))
    var lon = parseFloat(String(weatherLocation.longitude))
    if (!weatherEnabled || isNaN(lat) || isNaN(lon) || weatherProc.running) return
    weatherProc.command = ["curl", "-fsS", "--max-time", "5", "--max-filesize", "65536",
      "https://api.open-meteo.com/v1/forecast"
      + "?latitude=" + encodeURIComponent(String(lat))
      + "&longitude=" + encodeURIComponent(String(lon))
      + "&current=temperature_2m,weather_code,is_day&timezone=auto"]
    weatherProc.running = true
  }

  function applyWeather(raw) {
    if (!weatherEnabled) return
    if (!raw || raw.length > 65536) return
    var data
    try { data = JSON.parse(raw) } catch (e) { return }
    var current = WeatherModel.openMeteoCurrentCondition(data)
    if (!current) return
    var value = root.useImperial ? current.temp_F : current.temp_C
    if (String(value).length > 4) return
    weatherTemp = WeatherModel.formatTemp(value, root.useImperial)
    weatherIcon = WeatherModel.currentIcon(current, "")
  }

  onPasswordTextChanged: syncPasswordText()
  onInputEnabledChanged: {
    if (inputEnabled) Qt.callLater(forcePasswordFocus)
  }
  onLoadBackgroundChanged: {
    if (loadBackground) {
      resetAmbient()
      refreshWeather()
    }
  }
  onWeatherEnabledChanged: {
    if (!weatherEnabled) {
      weatherTemp = ""
      weatherIcon = ""
    } else if (loadBackground) {
      refreshWeather()
    }
  }

  Window.onActiveFocusItemChanged: Qt.callLater(restorePasswordFocus)
  Component.onCompleted: {
    resetAmbient()
    syncPasswordText()
    // The lock view is created already locked, so loadBackground starts true
    // and never changes: fetch here as well.
    if (loadBackground) refreshWeather()
    if (inputEnabled) Qt.callLater(forcePasswordFocus)
  }

  Timer {
    id: armTimer
    interval: 800
    onTriggered: root.activityArmed = true
  }

  Timer {
    id: idleTimer
    interval: root.idleTimeoutMs
    onTriggered: {
      root.recentActivity = false
      root.pointerStartX = NaN
      root.pointerStartY = NaN
    }
  }

  Timer {
    interval: 15 * 60 * 1000
    repeat: true
    running: root.loadBackground && root.weatherEnabled
    onTriggered: root.refreshWeather()
  }

  Process {
    id: locationProc
    command: ["/usr/bin/head", "-c", String(root.weatherLocationMaxBytes + 1),
      root.homeDir + "/.local/state/omarchy/settings/weather.json"]
    stdout: StdioCollector {
      onStreamFinished: root.applyWeatherLocation(text)
    }
  }

  Process {
    id: weatherProc
    stdout: StdioCollector {
      onStreamFinished: root.applyWeather(text)
    }
  }

  TextMetrics {
    id: dotMetrics
    font.family: Style.font.family
    font.pixelSize: root.passwordDotFontSize
    font.letterSpacing: root.passwordDotLetterSpacing
    text: "●".repeat(passwordInput.text.length)
  }

  SystemClock {
    id: clock
    precision: SystemClock.Minutes
  }

  Process {
    id: powerOff
    command: ["systemctl", "poweroff"]
  }

  Rectangle {
    anchors.fill: parent
    color: Commons.Color.background

    BackgroundMedia {
      id: wallpaper
      objectName: "lockWallpaper"
      anchors.fill: parent
      path: root.loadBackground ? (root.video ? root.videoPosterPath : root.backgroundPath) : ""
      version: root.backgroundVersion
      cached: true
      constrainDecode: true
      decodeSize: Qt.size(width, height)
    }

    // Blur + dim only while the password pod is up.
    MultiEffect {
      anchors.fill: wallpaper
      source: wallpaper
      autoPaddingEnabled: false
      blurEnabled: root.loadBackground && wallpaper.ready
      blurMax: 64
      blur: root.podShown ? 0.55 : 0.0
      brightness: root.podShown ? -0.12 : 0.0
      Behavior on blur { NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic } }
      Behavior on brightness { NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic } }
    }

    Rectangle {
      anchors.fill: parent
      color: "black"
      opacity: root.podShown ? 0.28 : 0.0
      Behavior on opacity { NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic } }
    }

    // Soft scrims keep the corner text readable on bright wallpapers.
    Rectangle {
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.bottom: parent.bottom
      height: parent.height * 0.4
      gradient: Gradient {
        GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0) }
        GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.45) }
      }
    }

    Rectangle {
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      height: 120
      visible: root.nowPlaying.length > 0
      gradient: Gradient {
        GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0.3) }
        GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0) }
      }
    }

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      onClicked: { root.noteActivity(); root.forcePasswordFocus() }
      onPositionChanged: function(mouse) { root.pointerMoved(mouse.x, mouse.y) }
    }

    // ---- Top-right: now playing ----
    Row {
      anchors.top: parent.top
      anchors.right: parent.right
      anchors.topMargin: root.edgeMargin
      anchors.rightMargin: root.edgeMargin
      spacing: 10
      visible: root.nowPlaying.length > 0

      Text {
        textFormat: Text.PlainText
        anchors.verticalCenter: parent.verticalCenter
        text: "󰝚"
        color: root.glassText
        font.family: Style.font.family
        font.pixelSize: 16
      }

      Text {
        textFormat: Text.PlainText
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(implicitWidth, 520)
        elide: Text.ElideRight
        text: root.nowPlaying
        color: root.glassText
        font.family: Style.font.family
        font.pixelSize: 15
      }
    }

    // ---- Bottom-left: clock, weather, date ----
    Column {
      anchors.left: parent.left
      anchors.bottom: parent.bottom
      anchors.leftMargin: root.edgeMargin + 8
      anchors.bottomMargin: root.edgeMargin
      spacing: 4

      Row {
        spacing: 26

        Text {
          id: bigClock
          textFormat: Text.PlainText
          text: root.uiLocale.toString(clock.date, "HH:mm")
          color: root.glassText
          font.family: Style.font.family
          font.pixelSize: 76
          font.weight: Font.Normal
        }

        Row {
          anchors.verticalCenter: bigClock.verticalCenter
          spacing: 10
          visible: root.weatherTemp.length > 0

          Text {
            textFormat: Text.PlainText
            anchors.verticalCenter: parent.verticalCenter
            text: root.weatherIcon
            color: root.glassText
            font.family: Style.font.family
            font.pixelSize: 34
          }

          Text {
            textFormat: Text.PlainText
            anchors.verticalCenter: parent.verticalCenter
            text: root.weatherTemp
            color: root.glassText
            font.family: Style.font.family
            font.pixelSize: 34
          }
        }
      }

      Text {
        textFormat: Text.PlainText
        leftPadding: 4
        text: {
          var d = root.uiLocale.toString(clock.date, strings.t("dateFormat"))
          var place = String(root.weatherLocation.name || "").slice(0, 60)
          return place.length > 0 && root.weatherTemp.length > 0 ? d + "  •  " + place : d
        }
        color: root.glassTextDim
        font.family: Style.font.family
        font.pixelSize: 15
      }
    }

    // ---- Center: avatar, name, password (active mode) ----
    Column {
      id: userPod
      anchors.centerIn: parent
      anchors.verticalCenterOffset: -40
      spacing: 18
      opacity: root.podShown ? 1 : 0
      scale: root.podShown ? 1 : 0.97
      visible: opacity > 0
      Behavior on opacity { NumberAnimation { duration: Style.duration(root.podShown ? 180 : 140); easing.type: Easing.OutCubic } }
      Behavior on scale { NumberAnimation { duration: Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut } }

      Item {
        anchors.horizontalCenter: parent.horizontalCenter
        width: root.avatarSize
        height: root.avatarSize

        Rectangle {
          anchors.fill: parent
          radius: width / 2
          color: Commons.Color.accent
          visible: faceImage.status !== Image.Ready

          Text {
            textFormat: Text.PlainText
            anchors.centerIn: parent
            text: root.displayName.length > 0 ? root.displayName.charAt(0) : "?"
            color: "#ffffff"
            font.family: Style.font.family
            font.pixelSize: Math.round(root.avatarSize * 0.44)
            font.weight: Font.Medium
          }
        }

        Image {
          id: faceImage
          anchors.fill: parent
          source: "file://" + root.facePath
          sourceSize: Qt.size(root.avatarSize * 2, root.avatarSize * 2)
          fillMode: Image.PreserveAspectCrop
          cache: false
          visible: false
        }

        Rectangle {
          id: avatarMask
          anchors.fill: parent
          radius: width / 2
          visible: false
          layer.enabled: true
        }

        MultiEffect {
          anchors.fill: parent
          source: faceImage
          visible: faceImage.status === Image.Ready
          maskEnabled: true
          maskSource: avatarMask
          maskThresholdMin: 0.5
          maskSpreadAtMin: 1.0
        }
      }

      Text {
        textFormat: Text.PlainText
        anchors.horizontalCenter: parent.horizontalCenter
        text: root.displayName
        color: root.glassText
        font.family: Style.font.family
        font.pixelSize: 22
        font.weight: Font.Medium
      }

      Item { width: 1; height: 2 }

      Row {
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: 10

        Rectangle {
          id: inputField
          width: root.fieldWidth
          height: root.fieldHeight
          radius: height / 2
          color: root.glass
          border.width: root.errorState ? 2 : (passwordInput.activeFocus ? 1 : 0)
          border.color: root.errorState ? root.errorColor : Qt.rgba(1, 1, 1, 0.45)
          clip: true

          TextInput {
            id: passwordInput
            anchors.fill: parent
            anchors.leftMargin: 22
            anchors.rightMargin: 22 + root.fingerprintReserve
            verticalAlignment: TextInput.AlignVCenter
            horizontalAlignment: TextInput.AlignLeft
            activeFocusOnPress: true
            clip: true
            enabled: root.inputEnabled && !root.authenticatingPassword
            readOnly: root.authenticatingPassword
            echoMode: TextInput.Password
            passwordCharacter: "●"
            passwordMaskDelay: 0
            color: root.glassText
            selectionColor: Commons.Color.lock.selection
            selectedTextColor: root.glassText
            font.family: Style.font.family
            font.pixelSize: text.length > 0 ? Math.max(1, Math.floor(root.passwordDotFontSize * root.passwordDotScale)) : root.fieldFontSize
            font.letterSpacing: text.length > 0 ? root.passwordDotLetterSpacing * root.passwordDotScale : 0
            cursorVisible: activeFocus && root.showPasswordCursor
            cursorDelegate: Rectangle {
              width: 2
              color: root.glassText
              visible: passwordInput.cursorVisible
            }

            onTextChanged: {
              if (!root.syncingPasswordText) root.passwordTextEdited(text)
              if (text.length > 0) root.noteActivity()
              if (text.length > 0 && root.failureMessage.length > 0) root.clearFailureRequested()
            }

            onAccepted: root.submitCurrent()

            // Middle-click pastes the primary selection; swallow it.
            MouseArea {
              anchors.fill: parent
              acceptedButtons: Qt.MiddleButton
              onPressed: function(mouse) { mouse.accepted = true }
            }

            Keys.onPressed: function(event) {
              root.noteActivity()
              root.noteKeyForFace()
              if (event.isAutoRepeat && root.dropsAutoRepeat(event.key)) {
                event.accepted = true
                return
              }
              // No paste: Qt would read the whole clipboard on the UI thread
              // before applying any length limit. Ctrl+V, Shift+Insert and the
              // Paste key all match StandardKey.Paste.
              if (event.matches(StandardKey.Paste)
                  || (event.key === Qt.Key_Insert && (event.modifiers & Qt.ShiftModifier))) {
                event.accepted = true
                return
              }
              if (event.key === Qt.Key_Escape || (event.modifiers & Qt.ControlModifier && event.key === Qt.Key_U)) {
                root.passwordTextEdited("")
                event.accepted = true
                return
              }
              // The lock surface can miss the compositor's Num Lock state, so the
              // keypad arrives as navigation keys; type the digit it is labelled with.
              var digit = root.keypadDigit(event)
              if (digit !== "") {
                passwordInput.insert(passwordInput.cursorPosition, digit)
                event.accepted = true
              }
            }
          }

          Text {
            textFormat: Text.PlainText
            anchors.fill: passwordInput
            anchors.leftMargin: 2
            text: root.authenticatingPassword ? Commons.I18n.t("lock.checking") : root.placeholderText
            visible: passwordInput.text.length === 0
            color: root.glassTextDim
            font.family: Style.font.family
            font.pixelSize: root.fieldFontSize
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
          }

          Text {
            id: fingerprintIcon
            objectName: "fingerprintIndicator"
            textFormat: Text.PlainText
            anchors.right: parent.right
            anchors.rightMargin: 18
            anchors.verticalCenter: parent.verticalCenter
            visible: root.fingerprintConfigured
            text: root.fingerprintUnavailable ? "󰺱" : "󰈷"
            color: root.fingerprintUnavailable ? root.errorColor : root.glassTextDim
            font.family: Style.font.family
            font.pixelSize: 18
          }
        }

        Rectangle {
          id: submitButton
          width: root.fieldHeight
          height: root.fieldHeight
          radius: width / 2
          readonly property bool active: passwordInput.text.length > 0 && !root.authenticatingPassword
          color: active ? (submitMouse.containsMouse ? Qt.lighter(Commons.Color.accent, 1.15) : Commons.Color.accent)
                        : (submitMouse.containsMouse ? root.glassHover : root.glass)

          Text {
            textFormat: Text.PlainText
            anchors.centerIn: parent
            text: root.authenticatingPassword ? "󰔟" : "󰁔"
            color: root.glassText
            font.family: Style.font.family
            font.pixelSize: 20
          }

          MouseArea {
            id: submitMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
              root.noteActivity()
              if (submitButton.active) root.submitCurrent()
              root.forcePasswordFocus()
            }
          }
        }
      }

      Column {
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: 4

        Text {
          objectName: "lockFailureMessage"
          textFormat: Text.PlainText
          anchors.horizontalCenter: parent.horizontalCenter
          width: root.fieldWidth + root.fieldHeight + 10
          horizontalAlignment: Text.AlignHCenter
          wrapMode: Text.WordWrap
          visible: text.length > 0
          text: root.errorState
            ? root.failureMessage
            : (root.showFaceMessage
              ? root.faceMessage
              : ((root.fingerprintConfigured && root.fingerprintUnavailable) ? Commons.I18n.t("lock.fingerprintUnavailable") : ""))
          // White with a soft shadow stays readable on any wallpaper.
          color: "white"
          font.family: Style.font.family
          font.pixelSize: 13
          layer.enabled: visible
          layer.effect: MultiEffect {
            shadowEnabled: true
            shadowColor: "#b0000000"
            shadowBlur: 0.4
            shadowVerticalOffset: 1
            shadowHorizontalOffset: 0
          }
        }

        // An ordinary camera can be fooled by a good photo, so say so while it looks.
        Text {
          objectName: "lockFaceCameraNote"
          textFormat: Text.PlainText
          anchors.horizontalCenter: parent.horizontalCenter
          width: root.fieldWidth + root.fieldHeight + 10
          horizontalAlignment: Text.AlignHCenter
          wrapMode: Text.WordWrap
          visible: !root.errorState && root.faceStatus === "validating" && !root.faceInfrared
          text: strings.t("face.noInfrared")
          color: root.glassTextDim
          font.family: Style.font.family
          font.pixelSize: 12
          layer.enabled: visible
          layer.effect: MultiEffect {
            shadowEnabled: true
            shadowColor: "#b0000000"
            shadowBlur: 0.4
            shadowVerticalOffset: 1
            shadowHorizontalOffset: 0
          }
        }
      }
    }

    // ---- Bottom-right: shut down + status ----
    Row {
      anchors.right: parent.right
      anchors.bottom: parent.bottom
      anchors.rightMargin: root.edgeMargin - 12
      anchors.bottomMargin: root.edgeMargin - 4
      spacing: 8

      Rectangle {
        height: root.shelfHeight
        width: powerRow.implicitWidth + 32
        radius: height / 2
        color: powerMouse.containsMouse ? root.glassHover : root.glass

        Row {
          id: powerRow
          anchors.centerIn: parent
          spacing: 10

          Text {
            textFormat: Text.PlainText
            anchors.verticalCenter: parent.verticalCenter
            text: "󰐥"
            color: root.glassText
            font.family: Style.font.family
            font.pixelSize: 16
          }

          Text {
            textFormat: Text.PlainText
            anchors.verticalCenter: parent.verticalCenter
            text: strings.t("shutDown")
            color: root.glassText
            font.family: Style.font.family
            font.pixelSize: 14
          }
        }

        MouseArea {
          id: powerMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: {
            root.noteActivity()
            if (root.inputEnabled) powerOff.running = true
          }
        }
      }

      Rectangle {
        height: root.shelfHeight
        width: statusRow.implicitWidth + 28
        radius: height / 2
        color: root.glass
        visible: root.batteryPercent >= 0

        Row {
          id: statusRow
          anchors.centerIn: parent
          spacing: 6

          Text {
            textFormat: Text.PlainText
            anchors.verticalCenter: parent.verticalCenter
            text: root.batteryIcon()
            color: root.glassText
            font.family: Style.font.family
            font.pixelSize: 16
          }

          Text {
            textFormat: Text.PlainText
            anchors.verticalCenter: parent.verticalCenter
            text: Commons.I18n.formatNumber(root.batteryPercent, 0) + "%"
            color: root.glassText
            font.family: Style.font.family
            font.pixelSize: 14
          }
        }
      }
    }
  }
}
