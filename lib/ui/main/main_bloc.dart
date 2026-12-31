import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:json_repair_flutter/json_repair_flutter.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:python_backend/python_runtime.dart';
import 'package:restart_app/restart_app.dart' as restart_app;
import 'package:roonmatrix/color_defs.dart';
import 'package:roonmatrix/data/demo_mode.dart';
import 'package:roonmatrix/data/file_repository.dart';
import 'package:roonmatrix/globals.dart';
import 'package:roonmatrix/model/config_definition.dart';
import 'package:roonmatrix/model/config_definition_area.dart';
import 'package:roonmatrix/model/config_definition_item.dart';
import 'package:roonmatrix/model/cover_model.dart';
import 'package:roonmatrix/model/item_type_structure.dart';
import 'package:roonmatrix/model/ping_data.dart';
import 'package:roonmatrix/ui/main/pending_zone_switch.dart';
import 'package:roonmatrix/ui/helper/string_extension.dart';
import 'package:roonmatrix/ui/helper/websocket_service.dart';
import 'package:roonmatrix/ui/layout/editable_multiline_text.dart';
import 'package:roonmatrix/ui/layout/editable_singleline_text.dart';
import 'package:roonmatrix/ui/layout/headline.dart';
import 'package:roonmatrix/ui/layout/icon_button_element.dart';
import 'package:roonmatrix/ui/layout/icon_text_button_element.dart';
import 'package:roonmatrix/ui/layout/key_val_items.dart';
import 'package:roonmatrix/ui/layout/list_items.dart';
import 'package:roonmatrix/ui/layout/map_list_items.dart';
import 'package:roonmatrix/ui/layout/select_box.dart';
import 'package:roonmatrix/ui/layout/switch_button.dart';
import 'package:roonmatrix/ui/main/main_event.dart';
import 'package:roonmatrix/ui/main/main_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
//ignore:depend_on_referenced_packages
import 'package:http/http.dart' as http;
import 'package:roonmatrix/ui/settings/settings_bloc.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:terminate_restart/terminate_restart.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:validators/validators.dart';
import 'package:window_manager/window_manager.dart';

class MainBloc extends Bloc<MainEvent, MainState> {
  final FileRepository fileRepository;
  final SettingsBloc settingsBloc;

  final Map<String, TextEditingController> controllerSearch = {
    "main": TextEditingController(),
    "info": TextEditingController(),
    "config": TextEditingController(),
    "log": TextEditingController(),
  };
  final List<String> allowedDeviceTypes = ['roonmatrix', 'coverplayer'];
  final int pollingIntervalInSeconds = 30;
  final int reconnectDelayInSeconds = 3;
  final int parallelScanTimeoutInMs = 300;
  final int portRestServer = 8000;
  final int portWebSocket = 8100;
  final bool restartWithConfirmation =
      Platform.isWindows || Platform.isLinux; // || Platform.isIOS
  final bool logAppCycleResume =
      false; // true: log AppCycleResume data with key logAppCycleResume + display localHostIp and state for this ip (exist in device list, info received, updatedAt)
  final bool logRestServerChecks =
      false; // true: log RestServer data with key checkRestServerOnResume
  final bool debugPing =
      false; // true: display time since last ping in seconds per device + display localHostIp and state for this ip (exist in device list, info received, updatedAt)

  http.Client client = http.Client();
  Map<String, dynamic> translations = {};
  List<WebSocketService> services = [];
  final Map<String, PendingZoneSwitch> pendingZoneSwitches = {}; // key: ip
  String inAppVirtualDeviceIp = '';

  bool isScanning = false;

  String? ipStart;
  String? ipEnd;
  Timer? timer;
  Timer? virtualDevicePingCheckOnRestarTimer;
  Timer? virtualDeviceNotFoundOrSendDataTimeOutOnRestarTimer;
  Timer? removeVirtualDeviceFromStateAndRestartTimer;
  Timer? appLifeCycleResumeTimer;
  Timer? loadInfoRestartTimer;
  Timer? getInfoRestartTimer;
  Display? primaryDisplay;

  MainBloc({required this.fileRepository, required this.settingsBloc})
    : super(const MainStateInitial()) {
    // ====================== //
    // event to state handler //
    // ====================== //
    on<MainEvent>((event, emit) async {
      if (event is MainStateLoadDefaults) {
        String localHostIp = '127.0.0.1';
        try {
          final info = NetworkInfo();
          localHostIp = (await info.getWifiIP()) ?? '127.0.0.1';
        } catch (e) {
          debugPrint(
            'error to get network ip: $e => use fallback to 127.0.0.1',
          );
        }

        if (Platform.isMacOS) {
          String macosVersion = await Globals.getMacosVersion();

          emit(
            state.copyWith(
              update: DateTime.now(),
              macosVersion: macosVersion,
              localHostIp: localHostIp,
            ),
          );
        }
        if (Platform.isIOS) {
          String iosVersion = await Globals.getIosVersion();
          String iosModel = await Globals.getIosModel();
          int iosMajorVersion = await Globals.getIosMajorVersion();
          bool isIPad = await Globals.isIPad();

          emit(
            MainStateLoaded(
              update: DateTime.now(),
              ipStart: state.ipStart,
              ipEnd: state.ipEnd,
              localHostIp: localHostIp,
              searchFilter: state.searchFilter,
              devices: [],
              activeDeviceIp: null,
              selectedDeviceIp: '',
              tileExpanded: {},
              connected: {},
              pingData: {},
              notifications: {},
              info: {},
              config: {},
              definitions: {},
              fieldValues: {},
              log: '',
              idle: false,
              disableListItemsRendering: false,
              subPageIdle: false,
              logMessage: '',
              spotifyAuthUrls: {},
              macosVersion: '',
              iosVersion: iosVersion,
              iosMajorVersion: iosMajorVersion,
              iosModel: iosModel,
              isIPad: isIPad,
              showRestartApproveModal: false,
              resetSpotifyTokens: false,
            ),
          );
        }
      }

      if (event is SetIpRange) {
        String? ipStart = event.ipStart;
        String? ipEnd = event.ipEnd;

        emit(
          state.copyWith(
            update: DateTime.now(),
            ipStart: ipStart,
            ipEnd: ipEnd,
          ),
        );
      }

      if (event is SetLogMessage) {
        String logMessage = event.msg;

        emit(state.copyWith(update: DateTime.now(), logMessage: logMessage));
      }

      if (event is ResetWebSocketServices) {
        doResetWebSocketServices();
      }

      if (event is SetPing) {
        String ip = event.ip;
        bool ping = event.ping;

        Map<String, PingData> pingData = Map.from(state.pingData);
        pingData[ip] = PingData(ping: ping, updatedAt: DateTime.now());
        emit(state.copyWith(update: DateTime.now(), pingData: pingData));
      }

      if (event is SetNotification) {
        String ip = event.ip;
        String message = event.message;

        Map<String, Set<String>> notifications = Map.from(state.notifications);
        Set<String> messages = notifications[ip] ?? {};
        messages.add(message);
        notifications[ip] = messages;
        emit(
          state.copyWith(update: DateTime.now(), notifications: notifications),
        );
      }

      if (event is RemoveNotification) {
        String ip = event.ip;
        String message = event.message;

        Map<String, Set<String>> notifications = Map.from(state.notifications);
        Set<String> messages = notifications[ip] != null
            ? notifications[ip] = {}
            : notifications[ip]!;
        messages.remove(message);
        notifications[ip] = messages;
        emit(
          state.copyWith(update: DateTime.now(), notifications: notifications),
        );

        Map<String, String> headers = {
          "Content-Type": 'application/json; charset=utf-8',
          "Accept": 'application/json',
        };

        Map<String, dynamic> payload = {"message": message};

        String url = 'http://$ip:$portRestServer/remove_notification/';
        try {
          Uri uri = Uri.parse(url);

          if (kDebugMode) {
            debugPrint('send remove_notification => payload: $payload');
          }
          http.Response response = await client.post(
            uri,
            headers: headers,
            body: json.encode(payload),
          );

          if (response.statusCode == 200) {
            if (kDebugMode) {
              debugPrint('RemoveNotification successful');
            }
          }
        } catch (e) {
          if (kDebugMode) {
            debugPrint('RemoveNotification error by access to $url: $e');
          }
        }
      }

      if (event is SetSelectedDeviceIp) {
        String ip = event.ip;

        emit(state.copyWith(update: DateTime.now(), selectedDeviceIp: ip));
      }

      if (event is SetRestartApproveMode) {
        bool showRestartApproveModal = event.enabled;

        emit(
          state.copyWith(
            update: DateTime.now(),
            showRestartApproveModal: showRestartApproveModal,
          ),
        );
      }

      if (event is SetConnected) {
        String ip = event.ip;
        bool connected = event.connected;

        Map<String, bool> connectedList = Map.from(state.connected);
        connectedList[ip] = connected;

        String? activeDeviceIp = getFirstDeviceConnectedIp(
          activeDeviceIp: state.activeDeviceIp ?? ip,
          info: state.info,
          connected: connectedList,
        );
        String selectedDeviceIp =
            (state.selectedDeviceIp.isEmpty ||
                !state.devices.contains(state.selectedDeviceIp))
            ? (activeDeviceIp ?? '') == '127.0.0.1'
                  ? inAppVirtualDeviceIp
                  : (activeDeviceIp ?? '')
            : state.selectedDeviceIp;
        if (kDebugMode && activeDeviceIp != state.activeDeviceIp) {
          debugPrint(
            'SetConnected => activeDeviceIp: $activeDeviceIp, selectedDeviceIp: $selectedDeviceIp',
          );
        }

        emit(
          state.copyWith(
            update: DateTime.now(),
            connected: connectedList,
            activeDeviceIp: activeDeviceIp,
            selectedDeviceIp: selectedDeviceIp,
          ),
        );
      }

      if (event is AddWebSocketService) {
        String ip = event.ip;
        String url = 'ws://$ip:$portWebSocket/ws';
        bool exist = false;

        for (WebSocketService service in services) {
          if (url == service.url) {
            exist = true;
            if (kDebugMode) {
              debugPrint(
                'WebSocketService @ ${DateTime.now().toLocal()}: ${service.url} => found and therefore not added again',
              );
            }

            break;
          }
        }

        if (!exist) {
          late final WebSocketService service;
          service = WebSocketService(
            ip: ip,
            port: portWebSocket,
            onInfoMessage: (String jsonStr) {
              if (jsonStr.isNotEmpty &&
                  jsonStr.startsWith('{') &&
                  jsonStr.endsWith('}')) {
                dynamic info = jsonDecode(jsonStr);
                if (kDebugMode) {
                  debugPrint(
                    'WebSocketService received data from device ${info['name']} @ ${DateTime.now().toLocal()}, app_displaystr: ${info['app_displaystr']}',
                  );
                }
                add(LoadInfo(ip: ip, info: info));
              }
            },
            onNotification: (String message) {
              setNotification(ip: ip, message: message);
            },
            onPing: () {
              if (kDebugMode) {
                debugPrint(
                  'WebSocketService received ping from ip $ip @ ${DateTime.now().toLocal()}',
                );
              }
              setPing(ip: ip, ping: true);
            },
            onConnect: (bool connected) {
              setConnected(ip: ip, connected: connected);
              if (!connected) {
                // remove only this service, not a newer one for the same url
                if (kDebugMode) {
                  debugPrint(
                    'remove WebSocketService @ ${DateTime.now().toLocal()}: ${service.url}',
                  );
                }
                service.dispose();
                services.remove(service);

                Future.delayed(
                  Duration(seconds: reconnectDelayInSeconds),
                  () => addWebSocketService(ip: ip),
                );
              }
            },
          );

          services.add(service..connect());
        }
      }

      if (event is LoadDevices) {
        List<String> existingServiceUrls = services
            .map((WebSocketService el) => el.url)
            .toList();

        for (String ip in event.devices) {
          String url = 'ws://$ip:$portWebSocket/ws';

          if (!existingServiceUrls.contains(url)) {
            if (kDebugMode) {
              debugPrint(
                'add WebSocketService @ ${DateTime.now().toLocal()}: $url',
              );
            }

            addWebSocketService(ip: ip);

            if (!state.config.containsKey(ip)) {
              getConfig(ip: ip);
            }
            getInfo(ip: ip);
          }
        }

        List<String> newWebSocketUrls = event.devices
            .map((String ip) => 'ws://$ip:$portWebSocket/ws')
            .toList();
        List<WebSocketService> servicesToRemove = [];
        for (WebSocketService service in services) {
          if (!newWebSocketUrls.contains(service.url)) {
            if (kDebugMode) {
              debugPrint(
                'remove WebSocketService @ ${DateTime.now().toLocal()}: ${service.url}',
              );
            }
            service.dispose();
            servicesToRemove.add(service);
          }
        }
        if (servicesToRemove.isNotEmpty) {
          for (WebSocketService service in servicesToRemove) {
            services.remove(service);
          }
        }

        if (kDebugMode) {
          debugPrint('active websocket connections: ${services.length}');
        }

        settingsBloc.initScrollSpeedDeviceMap(devices: event.devices);

        emit(
          state.copyWith(
            update: DateTime.now(),
            devices: event.devices,
            idle: false,
          ),
        );
      }

      if (event is LoadInfo) {
        Map<String, dynamic> newInfo = event.info;
        Map<String, dynamic> info = Map<String, dynamic>.from(state.info);

        Map<String, dynamic> spotifyAuthUrls = Map<String, dynamic>.from(
          state.spotifyAuthUrls,
        );

        String spotifyAuthUrl = '';
        if (newInfo.containsKey('spotify_auth_url')) {
          spotifyAuthUrl = newInfo['spotify_auth_url'];
          spotifyAuthUrls[event.ip] = spotifyAuthUrl;
          newInfo.remove('spotify_auth_url');
        }
        if (newInfo.containsKey('is_app_embedded') &&
            newInfo.containsKey('reboot_python') &&
            newInfo.containsKey('config_updated_at')) {
          bool isAppEmbedded = newInfo['is_app_embedded'];
          bool rebootPython = newInfo['reboot_python'];
          //String configUpdatedAt = newInfo['config_updated_at'];
          if (isAppEmbedded == true && rebootPython == true) {
            // if (inAppVirtualDeviceIp.isNotEmpty && !restartWithConfirmation) {
            //   sendExitNow();
            // }
            if (restartWithConfirmation == true) {
              setRestartApproveMode(enabled: true);
            }
            debugPrintAppCycleResume(text: 'loadInfoRestartTimer => start');
            loadInfoRestartTimer = Timer.periodic(Duration(seconds: 5), (
              Timer timer,
            ) {
              loadInfoRestartTimer!.cancel();
              debugPrintAppCycleResume(
                text: 'loadInfoRestartTimer => restartApp',
              );
              restartApp();
            });
          }
        }

        applyPendingZoneSwitch(ip: event.ip, info: newInfo, ordered: true);
        if (DemoMode.enabled) DemoMode.apply(newInfo);
        info[event.ip] = newInfo;

        if (kDebugMode) {
          debugPrint(
            'LoadInfo, ip: ${event.ip}, app_displaystr: ${info[event.ip]['app_displaystr']}',
          );
        }

        emit(
          state.copyWith(
            update: DateTime.now(),
            info: info,
            spotifyAuthUrls: spotifyAuthUrls,
          ),
        );
      }

      if (event is SetSearchFilter) {
        String type = event.type;
        String filter = event.filter;

        Map<String, String> searchFilter = Map.from(state.searchFilter);
        searchFilter[type] = filter;

        emit(
          state.copyWith(update: DateTime.now(), searchFilter: searchFilter),
        );
      }

      if (event is Searching) {
        SharedPreferences prefs = await SharedPreferences.getInstance();

        ipStart = prefs.getString('ipStart');
        ipEnd = prefs.getString('ipEnd');
        bool idle = event.idle ?? false;

        emit(
          state.copyWith(
            update: DateTime.now(),
            ipStart: ipStart,
            ipEnd: ipEnd,
            idle: idle,
          ),
        );

        searchDevices();
      }

      if (event is GetInfo) {
        String ip = event.ip;

        emit(state.copyWith(update: DateTime.now(), subPageIdle: true));

        String url = 'http://$ip:$portRestServer/info/';
        try {
          Uri uri = Uri.parse(url);

          http.Response response = await client.get(uri);
          if (response.statusCode == 200) {
            if (response.body.substring(0, 1) == '{') {
              Map<String, dynamic> json =
                  jsonDecode(
                        filterIllegalCharsFromJsonStr(
                          text: utf8.decode(response.bodyBytes),
                          messageHeader: 'GetInfo/info (raw)',
                        ),
                      )
                      as Map<String, dynamic>;

              Map<String, dynamic> info = Map<String, dynamic>.from(state.info);
              Map<String, dynamic> spotifyAuthUrls = Map<String, dynamic>.from(
                state.spotifyAuthUrls,
              );

              String spotifyAuthUrl = '';
              if (json.containsKey('spotify_auth_url')) {
                spotifyAuthUrl = json['spotify_auth_url'];
                spotifyAuthUrls[ip] = spotifyAuthUrl;
                json.remove('spotify_auth_url');
              }
              if (json.containsKey('is_app_embedded') &&
                  json.containsKey('reboot_python') &&
                  json.containsKey('config_updated_at')) {
                bool isAppEmbedded = json['is_app_embedded'];
                bool rebootPython = json['reboot_python'];
                //String configUpdatedAt = json['config_updated_at'];
                if (isAppEmbedded == true && rebootPython == true) {
                  // if (inAppVirtualDeviceIp.isNotEmpty &&
                  //     !restartWithConfirmation) {
                  //   sendExitNow();
                  // }
                  if (restartWithConfirmation == true) {
                    setRestartApproveMode(enabled: true);
                  }
                  debugPrintAppCycleResume(
                    text: 'getInfoRestartTimer => start',
                  );
                  getInfoRestartTimer = Timer.periodic(Duration(seconds: 5), (
                    Timer timer,
                  ) {
                    getInfoRestartTimer!.cancel();
                    debugPrintAppCycleResume(
                      text: 'getInfoRestartTimer => restartApp',
                    );
                    restartApp();
                  });
                }
              }

              applyPendingZoneSwitch(ip: ip, info: json, ordered: false);
              if (DemoMode.enabled) DemoMode.apply(json);
              info[ip] = json;

              String? activeDeviceIp = getFirstDeviceConnectedIp(
                activeDeviceIp: state.activeDeviceIp ?? ip,
                info: info,
                connected: state.connected,
              );
              String selectedDeviceIp =
                  (state.selectedDeviceIp.isEmpty ||
                      !state.devices.contains(state.selectedDeviceIp))
                  ? (activeDeviceIp ?? '') == '127.0.0.1'
                        ? inAppVirtualDeviceIp
                        : (activeDeviceIp ?? '')
                  : state.selectedDeviceIp;
              if (kDebugMode && activeDeviceIp != state.activeDeviceIp) {
                debugPrint(
                  'GetInfo => activeDeviceIp: $activeDeviceIp, selectedDeviceIp: $selectedDeviceIp',
                );
              }

              emit(
                state.copyWith(
                  update: DateTime.now(),
                  info: info,
                  subPageIdle: false,
                  spotifyAuthUrls: spotifyAuthUrls,
                  activeDeviceIp: activeDeviceIp,
                  selectedDeviceIp: selectedDeviceIp,
                ),
              );
            }
          }
        } catch (e) {
          if (kDebugMode) {
            debugPrint('GetInfo error by access to $url: $e');
          }
          emit(state.copyWith(update: DateTime.now(), subPageIdle: false));
        }
      }

      if (event is GetConfig) {
        String ip = event.ip;
        if (ip.isEmpty) {
          return;
        }

        emit(state.copyWith(update: DateTime.now(), subPageIdle: true));

        String url = 'http://$ip:$portRestServer/config/';
        try {
          Uri uri = Uri.parse(url);

          http.Response response = await client.get(uri);
          if (response.statusCode == 200) {
            if (response.body.substring(0, 1) == '{') {
              Map<String, dynamic> json =
                  jsonDecode(utf8.decode(response.bodyBytes))
                      as Map<String, dynamic>;

              ConfigDefinition deviceDefinitions = ConfigDefinition.fromJson(
                json['definitions'],
              );
              Map<String, ConfigDefinition> definitions =
                  Map<String, ConfigDefinition>.from(state.definitions);
              definitions[ip] = deviceDefinitions;

              Map<String, dynamic> fieldValues = Map<String, dynamic>.from(
                state.fieldValues,
              );
              fieldValues[ip] = getFieldValues(
                defs: deviceDefinitions,
                json: json['config'],
              );

              Map<String, dynamic> config = Map<String, dynamic>.from(
                state.config,
              );
              config[ip] = json['config'];

              emit(
                state.copyWith(
                  update: DateTime.now(),
                  config: config,
                  definitions: definitions,
                  fieldValues: fieldValues,
                  subPageIdle: false,
                ),
              );
            }
          }
        } catch (e) {
          if (kDebugMode) {
            debugPrint('GetConfig error by access to $url: $e');
          }
          emit(state.copyWith(update: DateTime.now(), subPageIdle: false));
        }
      }

      if (event is GetExitNow) {
        sendExitNow();
      }

      if (event is GetLog) {
        String ip = event.ip;
        int hours = event.hours;

        emit(
          state.copyWith(update: DateTime.now(), log: '', subPageIdle: true),
        );

        Map<String, String> headers = {
          "Content-Type": 'application/json',
          "Accept": 'application/json',
        };

        Map<String, dynamic> payload = {"hours": hours};

        String url = 'http://$ip:$portRestServer/log/';
        try {
          Uri uri = Uri.parse(url);

          if (kDebugMode) {
            debugPrint('websocket log request @ ${DateTime.now().toLocal()}');
          }
          http.Response response = await client.post(
            uri,
            headers: headers,
            body: json.encode(payload),
          );
          if (kDebugMode) {
            debugPrint(
              'websocket log response  @ ${DateTime.now().toLocal()} => statuscode: ${response.statusCode}, bodyBytes: ${response.contentLength}',
            );
          }
          if (response.statusCode == 200) {
            Uint8List bytes = response.bodyBytes;
            if (kDebugMode) {
              debugPrint(
                'websocket log @ ${DateTime.now().toLocal()} => decompress now...',
              );
            }
            String log = decompressZlib(bytes);
            if (kDebugMode) {
              debugPrint(
                'websocket log @ ${DateTime.now().toLocal()} => decompress done, log size: ${log.length}',
              );
            }

            emit(
              state.copyWith(
                update: DateTime.now(),
                log: log,
                subPageIdle: false,
              ),
            );
          }
        } catch (e) {
          if (kDebugMode) {
            debugPrint('GetLog error by access to $url: $e');
          }
          emit(
            state.copyWith(update: DateTime.now(), log: '', subPageIdle: false),
          );
        }
      }

      if (event is ZoneControl) {
        String ip = event.ip;
        String controlId = event.controlId;
        String cmd = event.cmd; // previous, next, shufflemode, playmode
        bool enable = event.enable;

        Map<String, String> headers = {
          "Content-Type": 'application/json; charset=utf-8',
          "Accept": 'application/json',
        };

        Map<String, dynamic> payload = {
          "control_id": controlId,
          "cmd": cmd,
          'enable': enable,
        };

        // show the new zone immediately and protect it against outdated info data
        PendingZoneSwitch? zoneSwitch;
        if (cmd == 'switch' && state.info[ip] != null) {
          zoneSwitch = PendingZoneSwitch(
            controlId: controlId,
            deviceControlId:
                pendingZoneSwitches[ip]?.deviceControlId ??
                state.info[ip]['control_id'],
          );
          pendingZoneSwitches[ip] = zoneSwitch;
          emit(
            state.copyWith(
              update: DateTime.now(),
              info: infoWithControlId(ip: ip, controlId: controlId),
            ),
          );
        }
        bool success = false;

        String url = 'http://$ip:$portRestServer/zone_control/';
        try {
          Uri uri = Uri.parse(url);

          if (kDebugMode) {
            debugPrint('send zone_control => payload: $payload');
          }
          http.Response response = await client.post(
            uri,
            headers: headers,
            body: json.encode(payload),
          );

          if (response.statusCode == 200) {
            // the device answers with false if the command was rejected
            success = response.body.trim() != 'false';
            if (kDebugMode) {
              debugPrint(
                'zoneControl => ip: $ip, controlId: $controlId, cmd: $cmd${payload['enable'] != null ? ', enable: $enable' : ''}',
              );
            }
          }
        } catch (e) {
          if (kDebugMode) {
            debugPrint('ZoneControl error by access to $url: $e');
          }
        }

        // ignore the result if a newer switch was requested in the meantime
        if (zoneSwitch != null &&
            identical(pendingZoneSwitches[ip], zoneSwitch)) {
          if (success) {
            zoneSwitch.acknowledge();
          } else {
            pendingZoneSwitches.remove(ip);
            if (state.info[ip] != null) {
              emit(
                state.copyWith(
                  update: DateTime.now(),
                  info: infoWithControlId(
                    ip: ip,
                    controlId: zoneSwitch.deviceControlId,
                  ),
                ),
              );
            }
          }
        }
      }

      if (event is SetPlayPosition) {
        String ip = event.ip;
        String controlId = event.controlId;
        Duration duration = event.duration; // duration is format h:mm:ss.mmmmmm

        Map<String, String> headers = {
          "Content-Type": 'application/json; charset=utf-8',
          "Accept": 'application/json',
        };

        Map<String, dynamic> payload = {
          "control_id": controlId,
          "position": duration.inSeconds,
        };

        String url = 'http://$ip:$portRestServer/set_play_position/';
        try {
          Uri uri = Uri.parse(url);

          if (kDebugMode) {
            debugPrint('send set_play_position => payload: $payload');
          }
          http.Response response = await client.post(
            uri,
            headers: headers,
            body: json.encode(payload),
          );

          if (response.statusCode == 200) {
            // Map<String, dynamic> info = Map<String, dynamic>.from(state.info);
            // if (state.info.containsKey(ip)) {
            //   info[ip] = updateZoneDataForControlId(
            //     info: info[ip],
            //     controlId: controlId,
            //     key: 'position',
            //     value: duration.inSeconds.toString(),
            //   );
            //   emit(state.copyWith(update: DateTime.now(), info: info));
            // }
            if (kDebugMode) {
              debugPrint(
                'SetPlayPosition => ip: $ip, controlId: $controlId, position: ${duration.inSeconds}',
              );
            }
          }
        } catch (e) {
          if (kDebugMode) {
            debugPrint('SetPlayPosition error by access to $url: $e');
          }
        }
      }

      if (event is ResetSpotifyTokensState) {
        emit(state.copyWith(update: DateTime.now(), resetSpotifyTokens: false));
      }

      if (event is ResetSpotifyTokens) {
        String ip = event.ip;

        Map<String, String> headers = {
          "Content-Type": 'application/json; charset=utf-8',
          "Accept": 'application/json',
        };

        Map<String, dynamic> payload = {};

        String url = 'http://$ip:$portRestServer/reset_spotify_tokens/';
        try {
          Uri uri = Uri.parse(url);

          if (kDebugMode) {
            debugPrint('send reset_spotify_tokens => payload: $payload');
          }
          http.Response response = await client.post(
            uri,
            headers: headers,
            body: json.encode(payload),
          );

          if (response.statusCode == 200) {
            String success = response.body;
            if (kDebugMode) {
              debugPrint('send reset_spotify_tokens => response: $success');
            }

            Map<String, dynamic> spotifyAuthUrls = Map<String, dynamic>.from(
              state.spotifyAuthUrls,
            );
            spotifyAuthUrls[ip] = '';

            emit(
              state.copyWith(
                update: DateTime.now(),
                spotifyAuthUrls: spotifyAuthUrls,
                resetSpotifyTokens: true,
              ),
            );
          }
        } catch (e) {
          if (kDebugMode) {
            debugPrint('ResetSpotifyTokens error: $e');
          }
        }
      }

      if (event is SetSpotifyAuthRedirectUrl) {
        String ip = event.ip;

        Map<String, String> headers = {
          "Content-Type": 'application/json; charset=utf-8',
          "Accept": 'application/json',
        };

        Map<String, dynamic> payload = {"url": event.url};

        String url = 'http://$ip:$portRestServer/spotify_auth_redirect_url/';
        try {
          Uri uri = Uri.parse(url);

          if (kDebugMode) {
            debugPrint('send spotify_auth_redirect_url => payload: $payload');
          }
          http.Response response = await client.post(
            uri,
            headers: headers,
            body: json.encode(payload),
          );

          if (response.statusCode == 200) {
            String success = response.body;
            if (kDebugMode) {
              debugPrint(
                'send spotify_auth_redirect_url => response: $success',
              );
            }

            Map<String, dynamic> spotifyAuthUrls = Map<String, dynamic>.from(
              state.spotifyAuthUrls,
            );
            spotifyAuthUrls[ip] = '*';

            emit(
              state.copyWith(
                update: DateTime.now(),
                spotifyAuthUrls: spotifyAuthUrls,
              ),
            );
          }
        } catch (e) {
          if (kDebugMode) {
            debugPrint('SetSpotifyAuthRedirectUrl error by access to $url: $e');
          }
        }
      }

      if (event is RestartPollingTimer) {
        doRestartPollingTimer();
      }

      if (event is DisableListItemsRendering) {
        bool disable = event.disable;

        emit(
          state.copyWith(
            update: DateTime.now(),
            disableListItemsRendering: disable,
          ),
        );
      }

      if (event is SetTilesExpanded) {
        emit(
          state.copyWith(
            update: DateTime.now(),
            tileExpanded: event.tileExpanded,
          ),
        );
      }

      if (event is SetTileExpanded) {
        Map<String, bool> tileExpanded = Map.from(state.tileExpanded);
        tileExpanded[event.name] = event.expanded;

        emit(
          state.copyWith(update: DateTime.now(), tileExpanded: tileExpanded),
        );
      }

      if (event is SelectDeviceBefore) {
        List<String> devices = getFilteredDevices();
        if (devices.isNotEmpty) {
          int index = devices.indexWhere(
            (String ip) => ip == state.selectedDeviceIp,
          );
          if (index == -1) {
            emit(
              state.copyWith(
                update: DateTime.now(),
                selectedDeviceIp: devices[devices.length - 1],
              ),
            );
          } else {
            if (index > 0) {
              emit(
                state.copyWith(
                  update: DateTime.now(),
                  selectedDeviceIp: devices[index - 1],
                ),
              );
            }
          }
        }
      }

      if (event is SelectDeviceNext) {
        List<String> devices = getFilteredDevices();
        if (devices.isNotEmpty) {
          int index = devices.indexWhere(
            (String ip) => ip == state.selectedDeviceIp,
          );
          if (index == -1) {
            emit(
              state.copyWith(
                update: DateTime.now(),
                selectedDeviceIp: devices[0],
              ),
            );
          } else {
            if (index >= 0 && index < (devices.length - 1)) {
              emit(
                state.copyWith(
                  update: DateTime.now(),
                  selectedDeviceIp: devices[index + 1],
                ),
              );
            }
          }
        }
      }

      if (event is ResetVirtualDeviceOnPingTimeout) {
        doResetVirtualDeviceOnPingTimeout();
      }

      if (event is RemoveVirtualDeviceFromState) {
        bool withSearching = event.withSearching;

        List<String> devices = state.devices;
        Map<String, dynamic> info = state.info;
        Map<String, PingData> pingData = state.pingData;

        if (state.localHostIp.isNotEmpty &&
            (devices.contains(state.localHostIp) ||
                info.containsKey(state.localHostIp))) {
          devices.remove(state.localHostIp);
          info.remove(state.localHostIp);
          pingData.remove(state.localHostIp);

          emit(
            state.copyWith(
              update: DateTime.now(),
              devices: devices,
              pingData: pingData,
              info: info,
            ),
          );
        }

        if (withSearching == true) {
          searching(idle: state.devices.isEmpty);
        }
      }

      if (event is RemoveVirtualDeviceFromStateAndRestartApp) {
        List<String> devices = state.devices;
        Map<String, dynamic> info = state.info;
        Map<String, PingData> pingData = state.pingData;

        if (state.localHostIp.isNotEmpty &&
            (devices.contains(state.localHostIp) ||
                info.containsKey(state.localHostIp))) {
          devices.remove(state.localHostIp);
          info.remove(state.localHostIp);
          pingData.remove(state.localHostIp);

          emit(
            state.copyWith(
              update: DateTime.now(),
              devices: devices,
              pingData: pingData,
              info: info,
            ),
          );

          debugPrintAppCycleResume(
            text: 'removeVirtualDeviceFromStateAndRestartTimer => start',
          );
          removeVirtualDeviceFromStateAndRestartTimer = Timer.periodic(
            Duration(seconds: 5),
            (Timer timer) {
              removeVirtualDeviceFromStateAndRestartTimer!.cancel();
              debugPrintAppCycleResume(
                text:
                    'removeVirtualDeviceFromStateAndRestartTimer => restartApp',
              );
              restartApp();
            },
          );
        }
      }
    });

    setPollingTimer();
    searching(idle: true);
  }

  // ============== //
  // public methods //
  // ============== //

  void debugPrintAppCycleResume({required String text}) {
    if (logAppCycleResume == true) {
      debugPrint('logAppCycleResume: $text');
    }
  }

  void doRestartPollingTimer() {
    if (timer == null || !timer!.isActive) {
      debugPrintAppCycleResume(text: 'doRestartPollingTimer');

      timer?.cancel();
      setPollingTimer();
    }
  }

  void doResetVirtualDeviceOnPingTimeout() async {
    debugPrintAppCycleResume(text: 'doResetVirtualDeviceOnPingTimeout');
    // wait for first ping after lifecycle resume
    final int pingCheckTimeout =
        45; // seconds after check if a ping was received (enough time to get first ping: scan + websocket connect + ping interval 15s), was 30
    final int pingTimeout =
        45; // seconds the last ping must be received, otherwise restartApp (ping refresh on device is set to 15 seconds)

    final SharedPreferences prefs = await SharedPreferences.getInstance();
    bool startInAppDeviceServer =
        prefs.getBool('startInAppDeviceServer') ?? true;

    if (startInAppDeviceServer == true) {
      debugPrintAppCycleResume(
        text: 'virtualDevicePingCheckOnRestarTimer => start',
      );
      virtualDevicePingCheckOnRestarTimer = Timer.periodic(
        Duration(seconds: pingCheckTimeout),
        (Timer timer) {
          virtualDevicePingCheckOnRestarTimer!.cancel();

          debugPrintAppCycleResume(
            text: 'virtualDevicePingCheckOnRestarTimer => timeout',
          );

          List<String> devices = state.devices;
          if (state.localHostIp.isNotEmpty &&
              devices.contains(state.localHostIp)) {
            DateTime? updatedAt = state.pingData[state.localHostIp]?.updatedAt;
            if (updatedAt == null ||
                DateTime.now().difference(updatedAt).inSeconds > pingTimeout) {
              debugPrintAppCycleResume(
                text:
                    'virtualDevicePingCheckOnRestarTimer => updatedAt: $updatedAt => removeVirtualDeviceFromStateAndRestartApp',
              );
              removeVirtualDeviceFromStateAndRestartApp(); // emit
            }
          }
        },
      );
    }
  }

  Future<void> restartApp() async {
    debugPrintAppCycleResume(text: 'restartApp => check requirements');
    if (Platform.isIOS) {
      await TerminateRestart.instance.restartApp(
        options: const TerminateRestartOptions(
          terminate: true,
          clearData: true,
          preserveKeychain: true,
          preserveUserDefaults: true,
        ),
      );
    }
    if (Platform.isAndroid || Platform.isMacOS) {
      final restart_app.RestartCapability capability =
          await restart_app.Restart.restartCapability();
      restart_app.RestartMode mode =
          restart_app.RestartMode.notificationFallback;
      if (capability.flutterEngineRestart == true) {
        mode = restart_app.RestartMode.flutterEngine;
        debugPrint('set RestartMode to flutterEngine');
      }
      if (capability.fullProcessRestart == true) {
        mode = restart_app.RestartMode.process;
        debugPrint('set RestartMode to process');
      }
      debugPrintAppCycleResume(text: 'restartApp => loadDefaults');
      loadDefaults(); // emit
      restart_app.Restart.restartApp(mode: mode, forceKill: true);
    }
  }

  void doResetWebSocketServices() {
    debugPrintAppCycleResume(
      text:
          'doResetWebSocketServices @ ${DateTime.now().toLocal()}, services: ${services.length}',
    );

    for (WebSocketService service in services) {
      service.dispose();
    }
    services = [];
  }

  Future<void> appLifeCycleResume() async {
    debugPrintAppCycleResume(text: 'appLifeCycleResume start');
    virtualDeviceNotFoundOrSendDataTimeOutOnRestarTimer?.cancel();
    removeVirtualDeviceFromStateAndRestartTimer?.cancel();
    loadInfoRestartTimer?.cancel();
    getInfoRestartTimer?.cancel();
    virtualDevicePingCheckOnRestarTimer?.cancel();
    appLifeCycleResumeTimer?.cancel();
    timer?.cancel();

    // wait 5 seconds for network connection after app resume (one-shot timer)
    appLifeCycleResumeTimer = Timer.periodic(Duration(seconds: 5), (Timer t) {
      appLifeCycleResumeTimer!.cancel();

      if (logAppCycleResume == true && logRestServerChecks == true) {
        checkRestServerOnResume(); // debug: rest server reachable via wifi ip and/or loopback?
      }

      doResetWebSocketServices();
      doRestartPollingTimer(); // Timer.periodic => emit Searching

      if (Globals.isMobileDevice() == true) {
        // python runtime is still running after resume => never start it a second time in the same process
        restartAppForVirtualDeviceNotFoundOrSendDataTimeOut(
          startPythonRuntimeIfOffline: false,
        ); // Future.delayed => emit LoadDefaults, call restartApp (no emit)
      }

      searching(idle: state.devices.isEmpty); // emit Searching
    });
    debugPrintAppCycleResume(text: 'appLifeCycleResume end');
  }

  Future<void> checkRestServerOnResume() async {
    // localHostIp is only set on app start => check if wifi ip has changed while app was paused
    String? currentWifiIp;
    try {
      currentWifiIp = await NetworkInfo().getWifiIP();
    } catch (e) {
      debugPrintAppCycleResume(
        text: 'checkRestServerOnResume => getWifiIP error: $e',
      );
    }
    debugPrintAppCycleResume(
      text:
          'checkRestServerOnResume @ ${DateTime.now().toLocal()} => state.localHostIp: ${state.localHostIp}, current wifi ip: $currentWifiIp, changed: ${currentWifiIp != state.localHostIp}',
    );

    final List<String> hosts = [state.localHostIp, '127.0.0.1'];
    if (currentWifiIp != null && !hosts.contains(currentWifiIp)) {
      hosts.insert(1, currentWifiIp);
    }

    for (final String host in hosts) {
      if (host.isEmpty) continue;
      for (final int port in [portRestServer, portWebSocket]) {
        final bool open = await isPortOpen(
          host,
          port,
          const Duration(seconds: 2),
        );
        debugPrintAppCycleResume(
          text:
              'checkRestServerOnResume @ ${DateTime.now().toLocal()} => $host:$port tcp open: $open',
        );
      }

      // tcp connect succeeds as soon as the kernel accepts the connection,
      // so check if the python servers really answer
      final Uri restUri = Uri.parse('http://$host:$portRestServer/');
      await probeHttp('rest (fresh client)', () => http.get(restUri));
      await probeHttp('rest (shared client)', () => client.get(restUri));
      // websocket server answers a plain http request with an error status if its event loop is alive
      await probeHttp(
        'websocket',
        () => http.get(Uri.parse('http://$host:$portWebSocket/ws')),
      );
    }
  }

  Future<void> probeHttp(
    String label,
    Future<http.Response> Function() request,
  ) async {
    try {
      final http.Response response = await request().timeout(
        const Duration(seconds: 3),
      );
      final String body = response.body;
      debugPrintAppCycleResume(
        text:
            'checkRestServerOnResume/probeHttp $label => status: ${response.statusCode}, body: ${body.substring(0, body.length < 80 ? body.length : 80)}',
      );
    } catch (e) {
      debugPrintAppCycleResume(
        text: 'checkRestServerOnResume/probeHttp $label => error: $e',
      );
    }
  }

  Future<void> startPythonRuntime() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    bool startInAppDeviceServer =
        prefs.getBool('startInAppDeviceServer') ?? true;

    debugPrintAppCycleResume(
      text:
          'startPythonRuntime => check requirements => startInAppDeviceServer: $startInAppDeviceServer',
    );

    if (startInAppDeviceServer == true) {
      debugPrintAppCycleResume(text: 'startPythonRuntime => pythonRuntimeInit');

      try {
        settingsBloc.setInAppServerStarted();
        pythonRuntimeInit();
      } catch (e) {
        debugPrintAppCycleResume(
          text:
              'startPythonRuntime => pythonRuntimeInit error: $e => restartApp',
        );
        restartApp();
      }
    }
  }

  Future<void> restartAppForVirtualDeviceNotFoundOrSendDataTimeOut({
    bool startPythonRuntimeIfOffline = true,
  }) async {
    final int pythonRuntimeStartTimeoutInSeconds = 120;
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    bool startInAppDeviceServer =
        prefs.getBool('startInAppDeviceServer') ??
        true; // preset with virtual device
    debugPrintAppCycleResume(
      text:
          'restartAppForVirtualDeviceNotFoundOrSendDataTimeOut check requirements => startInAppDeviceServer: $startInAppDeviceServer',
    );

    if (startInAppDeviceServer == true) {
      bool isOnline = state.localHostIp.isNotEmpty
          ? await isPortOpen(
              state.localHostIp,
              portRestServer,
              Duration(milliseconds: parallelScanTimeoutInMs),
            )
          : false;

      debugPrintAppCycleResume(
        text:
            'restartAppForVirtualDeviceNotFoundOrSendDataTimeOut => server: ${state.localHostIp}, isOnline: $isOnline',
      );

      if (isOnline == true) {
        inAppVirtualDeviceIp = state.localHostIp;
        debugPrintAppCycleResume(
          text:
              'restartAppForVirtualDeviceNotFoundOrSendDataTimeOut => doResetVirtualDeviceOnPingTimeout',
        );
        doResetVirtualDeviceOnPingTimeout(); // Future.delayed => emit RemoveVirtualDeviceFromStateAndRestartApp
      } else {
        if (state.localHostIp.isEmpty ||
            state.devices.contains(state.localHostIp) == false ||
            state.info.containsKey(state.localHostIp) == false) {
          debugPrintAppCycleResume(
            text:
                'restartAppForVirtualDeviceNotFoundOrSendDataTimeOut => removeVirtualDeviceFromState, startPythonRuntimeIfOffline: $startPythonRuntimeIfOffline',
          );
          removeVirtualDeviceFromState(withSearching: false); // emit
          if (startPythonRuntimeIfOffline == true) {
            startPythonRuntime();
          }
        }

        debugPrintAppCycleResume(
          text: 'virtualDeviceNotFoundOrSendDataTimeOutOnRestarTimer start',
        );
        virtualDeviceNotFoundOrSendDataTimeOutOnRestarTimer = Timer.periodic(
          Duration(seconds: pythonRuntimeStartTimeoutInSeconds),
          (Timer timer) {
            virtualDeviceNotFoundOrSendDataTimeOutOnRestarTimer!.cancel();
            debugPrintAppCycleResume(
              text:
                  'virtualDeviceNotFoundOrSendDataTimeOutOnRestarTimer timeout',
            );
            // auto-restart app if python runtime is not working 2 minutes ago since start
            if (state.localHostIp.isEmpty ||
                state.devices.contains(state.localHostIp) == false ||
                state.info.containsKey(state.localHostIp) == false) {
              debugPrintAppCycleResume(
                text:
                    'virtualDeviceNotFoundOrSendDataTimeOutOnRestarTimer => restartApp',
              );
              restartApp();
            } else {
              debugPrintAppCycleResume(
                text:
                    'virtualDeviceNotFoundOrSendDataTimeOutOnRestarTimer => doResetVirtualDeviceOnPingTimeout',
              );
              doResetVirtualDeviceOnPingTimeout(); // Future.delayed => emit RemoveVirtualDeviceFromStateAndRestartApp
            }
          },
        );
      }
    }
  }

  void stringExportToFile(String fileStr) async {
    if (fileStr.isNotEmpty) {
      FileSaveLocation? result;
      String fileName =
          'stringExport-${DateFormat('yyyyMMddTHHmmss').format(DateTime.now())}.txt';
      if (Globals.isDesktopDevice()) {
        result = await getSaveLocation(suggestedName: fileName);
        if (result == null) {
          // Operation was canceled by the user.
          return Future.value(null);
        }
      }

      if (result != null) {
        List<int> encoded = utf8.encode(fileStr);
        final Uint8List fileData = Uint8List.fromList(encoded);
        const String mimeType = 'text/plain';
        final XFile textFile = XFile.fromData(
          fileData,
          mimeType: mimeType,
          name: fileName,
        );

        if (kDebugMode) {
          debugPrint('stringExportToFile');
        }
        textFile.saveTo(result.path);
      }
    }
  }

  Future<bool?> exportData({
    required String name,
    required String ip,
    required String type,
  }) async {
    if (state.devices.isNotEmpty) {
      String search = state.searchFilter[type] as String;
      String fileStr = '';

      if (type == 'info') {
        Map<String, dynamic> info = Map.from(
          state.info[ip] as Map<String, dynamic>,
        );
        if (search.isNotEmpty) {
          info.removeWhere(
            (key, value) => !key.toLowerCase().contains(search.toLowerCase()),
          );
        }

        fileStr = info
            .map((k, v) {
              return MapEntry(k, '$k: $v');
            })
            .values
            .toList()
            .join('\n');
      }

      if (type == 'config' && state.config.containsKey(ip)) {
        fileStr = getPrettyJSONString(state.config[ip]);
      }

      if (type == 'log') {
        String log = state.log;
        if (log.isNotEmpty) {
          if (log.endsWith('"')) {
            log = log.substring(0, log.length - 1);
          }
          if (log.startsWith('"')) {
            log = log.substring(1);
          }
          log = log.replaceAll('\\n', '\n');
        }
        fileStr = log;
      }

      if (fileStr.isNotEmpty) {
        FileSaveLocation? result;
        String fileName =
            'roonmatrix-$name-$type-${DateFormat('yyyyMMddTHHmmss').format(DateTime.now())}.txt';
        if (Globals.isDesktopDevice()) {
          result = await getSaveLocation(suggestedName: fileName);
          if (result == null) {
            // Operation was canceled by the user.
            return Future.value(null);
          }
        }

        List<int> encoded = utf8.encode(fileStr);
        final Uint8List fileData = Uint8List.fromList(encoded);
        const String mimeType = 'text/plain';
        final XFile textFile = XFile.fromData(
          fileData,
          mimeType: mimeType,
          name: fileName,
        );

        try {
          if (Globals.isDesktopDevice()) {
            await textFile.saveTo(result!.path);
          } else {
            await fileRepository.write(
              subFolder: '',
              fileName: fileName,
              bytes: fileData,
            );
          }
          return Future.value(true);
        } catch (e) {
          if (kDebugMode) {
            debugPrint('save of $fileName error: $e');
          }
          return Future.value(false);
        }
      }
    }

    return Future.value(null);
  }

  String? getFieldType({required ConfigDefinitionItem fieldDefinition}) {
    String? fieldType;

    if (fieldDefinition.editable == true) {
      fieldType = 'text';

      if (fieldDefinition.type.type.startsWith('multiline')) {
        fieldType = 'multiline-text';
      }

      if (fieldDefinition.type.type.startsWith('int')) {
        fieldType = 'int';
      }

      if (fieldDefinition.type.type == 'bool') {
        fieldType = 'bool';
      }

      if (fieldDefinition.type.type.startsWith('list')) {
        fieldType = 'list';
        if (fieldDefinition.type.structure.isEmpty) {
          fieldType = fieldDefinition.type.type.startsWith('list(')
              ? 'listItemsPredefinedLength'
              : 'listItems';
        }
        if (fieldDefinition.type.structure.length == 2) {
          List<String> names = ['key', 'val'];
          String name1 = fieldDefinition.type.structure[0].name;
          String name2 = fieldDefinition.type.structure[1].name;
          if (name1 != name2 &&
              names.contains(name1) &&
              names.contains(name2)) {
            fieldType = 'keyValItems';
          }
        }
      }
    }

    return fieldType;
  }

  Map getFieldValues({
    required ConfigDefinition defs,
    required Map<String, dynamic> json,
  }) {
    Map fieldValues = {};

    for (String areaKey in json.keys) {
      Map<String, dynamic> area = json[areaKey];
      if (area.keys.isNotEmpty) {
        fieldValues[areaKey] = {};

        for (String fieldKey in area.keys) {
          ConfigDefinitionItem? fieldDefinition = defs.area
              .firstWhereOrNull((ConfigDefinitionArea el) => el.name == areaKey)
              ?.items
              .firstWhereOrNull(
                (ConfigDefinitionItem el) => el.name == fieldKey,
              );
          if (fieldDefinition != null) {
            String? fieldType = getFieldType(fieldDefinition: fieldDefinition);
            if (fieldType != null) {
              if (fieldType == 'int') {
                fieldValues[areaKey][fieldKey] = int.parse(area[fieldKey]);
              }
              if (fieldType == 'bool') {
                fieldValues[areaKey][fieldKey] = bool.parse(
                  area[fieldKey].toString().toLowerCase(),
                );
              }
              if (fieldType == 'text' ||
                  fieldType == 'multiline-text' ||
                  fieldType.startsWith('list') ||
                  fieldType == 'keyValItems') {
                fieldValues[areaKey][fieldKey] = area[fieldKey];
              }
              if (kDebugMode) {
                debugPrint(
                  'area: $areaKey, field: $fieldKey, value: ${fieldValues[areaKey][fieldKey]}, fieldType: $fieldType',
                );
              }
            }
          }
        }
      }
    }

    return fieldValues;
  }

  bool validateUrl({required String text, required String type}) {
    bool valid = true;

    if (type.startsWith('url(')) {
      List<String> protocols = type.substring(4, type.length - 1).split(',');
      valid = false;
      if (protocols.isNotEmpty) {
        for (String protocol in protocols) {
          if (text.startsWith('$protocol://')) {
            valid = true;
          }
        }
        if (valid == true) {
          valid = isURL(text, requireTld: true, requireProtocol: true);
        }
      }
    }

    return valid;
  }

  bool validateNumber({required int num, required String type}) {
    bool valid = true;

    if (type.startsWith('int(')) {
      List<String> minMax = type.substring(4, type.length - 1).split(',');
      if (minMax.length == 2) {
        int? min = int.tryParse(minMax[0]);
        int? max = int.tryParse(minMax[1]);
        if (min != null && max != null && (num < min || num > max)) {
          valid = false;
        }
      }
    }

    return valid;
  }

  bool validateText({
    required String text,
    ConfigDefinitionItem? fieldDefinition,
    required String type,
  }) {
    bool valid = true;

    if (text == '') {
      valid = false;
    }

    if (type.startsWith('string(')) {
      List<String> minMax = type.substring(7, type.length - 1).split(',');
      int? min = int.tryParse(minMax[0]);
      int? max = int.tryParse(minMax[1]);
      if (min != null &&
          max != null &&
          (text.length < min || text.length > max)) {
        valid = false;
      }
    }

    if (valid == true &&
        fieldDefinition != null &&
        fieldDefinition.unit == 'json' &&
        fieldDefinition.type.structure.isNotEmpty) {
      if (text.length < 2) {
        valid = false;
      }
      if (valid == true && !text.startsWith('{')) {
        valid = false;
      }
      if (valid == true && !text.endsWith('}')) {
        valid = false;
      }
      if (valid == true) {
        try {
          jsonDecode(text.replaceAll("'", '"'));
        } catch (e) {
          valid = false;
        }
      }
    }

    if (valid == true &&
        fieldDefinition != null &&
        fieldDefinition.unit == 'json list' &&
        fieldDefinition.type.structure.isNotEmpty) {
      if (text.length < 2) {
        valid = false;
      }
      if (text == '[]') {
        return true;
      }
      if (valid == true && !text.startsWith('[{')) {
        valid = false;
      }
      if (valid == true && !text.endsWith('}]')) {
        valid = false;
      }
      if (valid == true) {
        try {
          jsonDecode(text.replaceAll("'", '"'));
        } catch (e) {
          valid = false;
        }
      }
    }

    if (valid == true && type.startsWith('url')) {
      valid = validateUrl(text: text, type: type);
    }

    return valid;
  }

  bool validateList({
    required String jsonStr,
    required ConfigDefinitionItem fieldDefinition,
  }) {
    bool valid = true;
    List<dynamic> fieldValues = jsonDecode(jsonStr.replaceAll("'", '"'));

    for (int idx = 0; idx < fieldValues.length; idx++) {
      if (getFieldType(fieldDefinition: fieldDefinition) != null &&
          getFieldType(
            fieldDefinition: fieldDefinition,
          )!.startsWith('listItems')) {
        List<dynamic> items = fieldValues[idx];
        for (int key = 0; key < items.length; key++) {
          bool itemValid = validateText(
            text: fieldValues[idx][key],
            type: 'string',
          );
          if (itemValid == false) {
            return false;
          }
        }
      } else {
        Map<String, dynamic> map = fieldValues[idx];
        for (String key in map.keys) {
          String fieldType = fieldDefinition.type.structure
              .firstWhere((ItemTypeStructure el) => el.name == key)
              .type;

          if (fieldType.startsWith('int')) {
            int? num = int.tryParse(fieldValues[idx][key].toString());
            if (num == null) {
              return false;
            }
            bool itemValid = validateNumber(num: num, type: fieldType);
            if (itemValid == false) {
              return false;
            }
          }

          if (fieldType.startsWith('url')) {
            bool itemValid = validateUrl(
              text: fieldValues[idx][key],
              type: fieldType,
            );
            if (itemValid == false) {
              return false;
            }
          }

          if (fieldType.startsWith('string') || fieldType.endsWith('string')) {
            bool itemValid = validateText(
              text: fieldValues[idx][key],
              type: fieldType,
            );
            if (itemValid == false) {
              return false;
            }
          }
        }
      }
    }

    return valid;
  }

  String filterIllegalCharsFromJsonStr({
    required String text,
    String messageHeader = '*',
  }) {
    String filtered = text;
    //filtered = filtered.replaceAll(r'\\\"', "'");

    return filtered;
  }

  bool validateAll({
    required ConfigDefinition definitions,
    required Map fieldValues,
  }) {
    bool validData = false;
    bool test = true;
    outerLoop:
    for (String areaKey in fieldValues.keys) {
      for (String fieldKey in fieldValues[areaKey].keys) {
        ConfigDefinitionItem? fieldDefinition = definitions.area
            .firstWhereOrNull((ConfigDefinitionArea el) => el.name == areaKey)
            ?.items
            .firstWhereOrNull((ConfigDefinitionItem el) => el.name == fieldKey);
        if (fieldDefinition != null &&
            fieldDefinition.editable == true &&
            !fieldDefinition.noValidation) {
          String? fieldType = getFieldType(fieldDefinition: fieldDefinition);
          if (fieldType != null) {
            if (fieldType == 'int') {
              test =
                  fieldValues[areaKey][fieldKey] != '' &&
                  validateNumber(
                    num: int.parse(fieldValues[areaKey][fieldKey].toString()),
                    type: fieldDefinition.type.type,
                  );
            } else if (fieldType == 'list') {
              test = validateList(
                jsonStr: fieldValues[areaKey][fieldKey].toString(),
                fieldDefinition: fieldDefinition,
              );
            } else {
              test = validateText(
                text: fieldValues[areaKey][fieldKey].toString(),
                fieldDefinition: fieldDefinition,
                type: fieldDefinition.type.type,
              );
            }

            if (!test) break outerLoop;
          }
        }
      }
    }
    validData = test;

    return validData;
  }

  String getListFieldUnit(String type) {
    String unit = '';

    if (type.startsWith('int(')) {
      List<String> minMax = type.substring(4, type.length - 1).split(',');
      if (minMax.length == 2) {
        int? min = int.tryParse(minMax[0]);
        int? max = int.tryParse(minMax[1]);
        if (min != null && max != null) {
          unit = ' ($min-$max)';
        }
      }
    }

    return unit;
  }

  Future<bool> setCustomMessage({
    required String ip,
    required String message,
    required String option,
  }) async {
    Map<String, String> headers = {
      "Content-Type": 'application/json',
      "Accept": 'application/json',
    };

    Map<String, dynamic> payload = {"message": message, "option": option};

    String url = 'http://$ip:$portRestServer/message/';
    try {
      Uri uri = Uri.parse(url);

      http.Response response = await client.post(
        uri,
        headers: headers,
        body: json.encode(payload),
      );
      if (response.statusCode == 200) {
        if (kDebugMode) {
          debugPrint('message => ip: $ip, payload: $payload');
        }

        return Future.value(true);
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Message error by access to $url: $e');
      }
      return Future.value(false);
    }

    return Future.value(false);
  }

  Future<bool> saveConfig({
    required String name,
    required String ip,
    required dynamic data,
  }) async {
    if (state.devices.isNotEmpty) {
      Map<String, String> headers = {
        "Content-Type": 'application/json; charset=utf-8',
        "Accept": 'application/json',
      };
      String jsonStr = '';

      try {
        jsonStr = jsonEncode(data);
        if (kDebugMode) {
          debugPrint('saveConfig, name: $name, ip: $ip, data: $jsonStr');
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('Setup jsonEncode error: $e');
        }
        Future.value(false);
      }

      String url = 'http://$ip:$portRestServer/setup/';
      try {
        Uri uri = Uri.parse(url);
        Map<String, dynamic> payload = {"data": jsonStr};

        http.Response response = await client.post(
          uri,
          headers: headers,
          body: json.encode(payload),
        );

        if (response.statusCode == 200) {
          if (kDebugMode) {
            debugPrint('setup => ip: $ip, data: $jsonStr');
          }
          return Future.value(true);
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('Setup error by access to $url: $e');
        }
      }
    }

    return Future.value(false);
  }

  Future<bool> saveLiveControl({
    required String ip,
    required String control,
    required String value,
  }) async {
    Map<String, String> headers = {
      "Content-Type": 'application/json',
      "Accept": 'application/json',
    };

    Map<String, dynamic> payload = {"control": control, "value": value};

    Map<String, dynamic> config = Map<String, dynamic>.from(state.config);
    config[ip]['SYSTEM'][control] = value;
    updateStateConfig(ip: ip, config: config);

    String url = 'http://$ip:$portRestServer/livecontrol/';
    try {
      Uri uri = Uri.parse(url);

      http.Response response = await client.post(
        uri,
        headers: headers,
        body: json.encode(payload),
      );
      if (response.statusCode == 200) {
        if (kDebugMode) {
          debugPrint('LiveControl => ip: $ip, payload: $payload');
        }

        return Future.value(true);
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('LiveControl error by access to $url: $e');
      }
      return Future.value(false);
    }

    return Future.value(false);
  }

  Future<bool?> exportDevicesData() async {
    if (state.devices.isNotEmpty) {
      String search = state.searchFilter['main'] as String;
      String fileStr = '';
      String fileName =
          'roonmatrix-devices-${DateFormat('yyyyMMddTHHmmss').format(DateTime.now())}.txt';

      for (int idx = 0; idx < state.devices.length; idx++) {
        dynamic i = state.info[state.devices[idx]];
        if (search.isEmpty ||
            (i['name'] as String).toLowerCase().contains(
              search.toLowerCase(),
            )) {
          String zoneName = '';
          if (i['control_id'] != null) {
            String controlId = i['control_id'];
            if (i['channels'] != null && i['channels'][controlId] != null) {
              if (i['channels'][controlId] == 'webserver' ||
                  i['channels'][controlId] == 'spotifyconnect') {
                zoneName = controlId;
              } else {
                zoneName = i['channels'][controlId];
              }
            }
          }
          fileStr +=
              'name: ${i['name']}  |  ip: ${state.devices[idx]}  |  time: ${i['time']}  |  zone: $zoneName  |  playcount: ${i['playcount']}\n';
        }
      }

      if (fileStr.isNotEmpty) {
        FileSaveLocation? result;
        if (Globals.isDesktopDevice()) {
          result = await getSaveLocation(suggestedName: fileName);
          if (result == null) {
            // Operation was canceled by the user.
            return Future.value(null);
          }
        }

        List<int> encoded = utf8.encode(fileStr);
        final Uint8List fileData = Uint8List.fromList(encoded);
        const String mimeType = 'text/plain';
        final XFile textFile = XFile.fromData(
          fileData,
          mimeType: mimeType,
          name: fileName,
        );

        try {
          if (Globals.isDesktopDevice()) {
            await textFile.saveTo(result!.path);
          } else {
            await fileRepository.write(
              subFolder: '',
              fileName: fileName,
              bytes: fileData,
            );
          }
          return Future.value(true);
        } catch (e) {
          if (kDebugMode) {
            debugPrint('save of $fileName error: $e');
          }
          return Future.value(false);
        }
      }
    }

    return Future.value(null);
  }

  Future<bool> isPortOpen(String ip, int port, Duration timeout) async {
    try {
      final Socket socket = await Socket.connect(ip, port, timeout: timeout);
      socket.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<List<String>> parallelScan({
    required String subnet,
    required int start,
    required int end,
    required int port,
    required bool withLocalHostIp,
  }) async {
    final List<Future> futures = <Future>[];
    final List<String> found = [];
    Duration timeout = Duration(milliseconds: parallelScanTimeoutInMs);

    debugPrint('virtual in-app device ip: ${state.localHostIp}');

    // get debug log in linux snap:
    // final file = File('/home/parallels/flutter_debug.log');
    // await file.writeAsString(
    //   'virtual in-app device ip: $localHostIp\n',
    //   mode: FileMode.append,
    // );

    if (withLocalHostIp == true) {
      futures.add(
        isPortOpen(state.localHostIp, port, timeout).then((open) {
          if (open) {
            if (kDebugMode) {
              debugPrint('Open: ${state.localHostIp}:$port');
            }
            found.add(state.localHostIp);
            inAppVirtualDeviceIp = state.localHostIp;
          }
        }),
      );
    }

    if (start > 0 && end > 0 && subnet.isNotEmpty) {
      for (int i = start; i <= end; i++) {
        String ip = '$subnet.$i';
        if (ip != state.localHostIp || !withLocalHostIp) {
          futures.add(
            isPortOpen(ip, port, timeout).then((open) {
              if (open) {
                if (kDebugMode) {
                  debugPrint('Open: $ip:$port');
                }
                found.add(ip);
              }
            }),
          );
        }
      }
    }

    if (futures.isNotEmpty) await Future.wait(futures);

    return found;
  }

  Future<void> searchDevices() async {
    if (kDebugMode) {
      debugPrint('searchDevices, isScanning: $isScanning');
    }

    if (isScanning == true) {
      debugPrintAppCycleResume(
        text: 'searchDevices skipped: networkscan is running...',
      );
    } else {
      List<String> devices = [];
      isScanning = true;

      SharedPreferences prefs = await SharedPreferences.getInstance();
      bool startInAppDeviceServer =
          prefs.getBool('startInAppDeviceServer') ?? true;

      try {
        if (kDebugMode) {
          debugPrint('start networkscan');
        }

        if ((ipStart != null && ipEnd != null) ||
            startInAppDeviceServer == true) {
          final int firstHostId = ipStart != null && ipEnd != null
              ? int.parse(ipStart!.split('.').last)
              : 0;
          final int lastHostId = ipStart != null && ipEnd != null
              ? int.parse(ipEnd!.split('.').last)
              : 0;
          final String subnet = ipStart != null && ipEnd != null
              ? ipStart!.substring(0, ipStart!.lastIndexOf('.'))
              : '';

          List<String> ipList = await parallelScan(
            subnet: subnet,
            start: firstHostId,
            end: lastHostId,
            port: portRestServer,
            withLocalHostIp: startInAppDeviceServer,
          );
          debugPrintAppCycleResume(text: 'searchDevices tcp open: $ipList');

          for (String ip in ipList) {
            if (kDebugMode) {
              debugPrint('found device on ip: $ip');
            }

            String url = 'http://$ip:$portRestServer/';
            Uri uri = Uri.parse(url);

            if (kDebugMode) {
              debugPrint('test rest-api route: $url');
            }
            try {
              http.Response response = await client.get(uri);
              if (response.statusCode == 200) {
                if (response.body.substring(0, 1) == '{') {
                  Map<String, dynamic> json =
                      jsonDecode(
                            filterIllegalCharsFromJsonStr(
                              text: utf8.decode(response.bodyBytes),
                              messageHeader: 'searchDevices/type (raw)',
                            ),
                          )
                          as Map<String, dynamic>;
                  if (json['type'] != null &&
                      json['name'] != null &&
                      json['time'] != null &&
                      allowedDeviceTypes.contains(json['type'])) {
                    if (kDebugMode) {
                      debugPrint(
                        '${json['type']} device found on ip: $ip, name: ${json['name']}, time: ${json['time']}',
                      );
                    }

                    devices.add(ip);
                  }
                }
              }
            } catch (e) {
              debugPrintAppCycleResume(
                text: 'searchDevices error by access to $url: $e',
              );
            }
          }

          if (devices.isNotEmpty && state.info.isEmpty) {
            List<String> iplist = state.info.keys.toList();
            for (String device in devices) {
              if (!iplist.contains(device)) {
                if (kDebugMode) {
                  debugPrint('get missing info data at start: $device');
                }

                if (!state.config.containsKey(device)) {
                  getConfig(ip: device);
                }
                getInfo(ip: device);
              }
            }
          }
          debugPrintAppCycleResume(
            text: 'searchDevices => LoadDevices: $devices',
          );
          add(LoadDevices(devices: devices));
        }

        isScanning = false;
      } catch (e) {
        if (kDebugMode) {
          debugPrint('general ip scan error: $e');
        }

        isScanning = false;
      }
    }
  }

  CoverModel? getRoonCoverModel({
    required Map<String, dynamic> channels,
    required String zoneName,
    required dynamic zone,
    required bool idle,
  }) {
    String? coverUrl = zone['cover'];
    if (channels.values.contains(zoneName) &&
        ((!idle && zone['status'] == 'playing') ||
            (idle == true && zone['status'] != 'playing'))) {
      String controlId = channels.keys.firstWhere(
        (el) => channels[el] == zoneName,
      );
      String hash = md5
          .convert(
            utf8.encode(
              '$controlId-${zone['artist']}-${zone['album']}-${zone['track']}-${zone['status']}-$coverUrl',
            ),
          )
          .toString();
      bool isRadio = zone['total'] == null;
      CoverModel coverModel = CoverModel(
        hash: hash,
        controlId: controlId,
        zoneName: zoneName,
        isRadio: isRadio,
        coverUrl: coverUrl ?? '',
        artist: zone['artist'] ?? '',
        album: zone['album'] ?? '',
        track: zone['track'] ?? '',
        status: zone['status'],
      );

      return coverModel;
    }

    return null;
  }

  CoverModel? getWebCoverModel({
    required Map<String, dynamic> channels,
    required String zoneName,
    required dynamic zone,
    required bool idle,
    required bool showWebCoverNotRunning,
  }) {
    String? coverUrl = zone['cover'];
    // debugPrint(
    //     'showWebCoverNotRunning: $showWebCoverNotRunning, idle: $idle, status: ${zone['status']}');
    if (channels.keys.contains(zoneName) &&
        ((!idle && zone['status'] == 'playing') ||
            (idle == true && zone['status'] == 'paused') ||
            (idle == true &&
                showWebCoverNotRunning == true &&
                zone['status'] == 'not running'))) {
      bool isRadio =
          zone['zone'] == 'Apple Music' &&
          zone['sourcetype'] == 'stream' &&
          zone['position'] ==
              '0'; // if this is a radio stream, set this prop to true (at the moment a radio stream is recognized by sourcetype is stream and playpos is 0, because playpos is not counting on radio streams)
      isRadio =
          false; // fix for AppleMusic because the delay is too big (every stream with position:0 will be disabling the prev/next button for isRadio == true, but the next infodata update will be loaded 10-15sec later)
      String hash = md5
          .convert(
            utf8.encode(
              '$zoneName-${zone['artist']}-${zone['album']}-${zone['track']}-${zone['status']}-$coverUrl',
            ),
          )
          .toString();
      CoverModel coverModel = CoverModel(
        hash: hash,
        controlId: zoneName,
        zoneName: zoneName,
        isRadio: isRadio,
        coverUrl: coverUrl ?? '',
        artist: zone['artist'] ?? '',
        album: zone['album'] ?? '',
        track: zone['track'] ?? '',
        status: zone['status'] ?? '',
      );

      return coverModel;
    }

    return null;
  }

  List<CoverModel> getCoversModel({required bool showWebCoverNotRunning}) {
    Map<String, dynamic> info = state.info;
    String? activeDeviceIp = state.selectedDeviceIp.isNotEmpty
        ? state.selectedDeviceIp
        : state.activeDeviceIp;

    List<CoverModel> covers = [];

    if (info != {}) {
      if (info.keys.isNotEmpty) {
        if (activeDeviceIp == null) {
          return [];
        }

        if (kDebugMode) {
          debugPrint(
            'getCoversModel from connected device with ip: $activeDeviceIp',
          );
        }
        Map<String, dynamic> roonPlayouts =
            info[activeDeviceIp]['roon_playouts'];
        Map<String, dynamic> channels = info[activeDeviceIp]['channels'];

        for (String zoneName in roonPlayouts.keys) {
          CoverModel? coverModel = getRoonCoverModel(
            channels: channels,
            zoneName: zoneName,
            zone: roonPlayouts[zoneName],
            idle: false,
          );
          if (coverModel != null) {
            covers.add(coverModel);
          }
        }

        Map<String, dynamic> webPlayouts = info[activeDeviceIp]['web_playouts'];
        for (String serverName in webPlayouts.keys) {
          List<dynamic> zones = webPlayouts[serverName];
          for (dynamic zone in zones) {
            if (zone != null) {
              String zoneName = '$serverName-${zone['zone']}';
              if (kDebugMode) {
                debugPrint('zoneName: $zoneName');
              }

              if (zoneName.endsWith('-SpotifyConnect') &&
                  info[activeDeviceIp]['enable_spotify_connect'] == true &&
                  info[activeDeviceIp]['spotify_connect_authorized'] == false) {
                continue;
              }

              CoverModel? coverModel = getWebCoverModel(
                channels: channels,
                zoneName: zoneName,
                zone: zone,
                idle: false,
                showWebCoverNotRunning: showWebCoverNotRunning,
              );
              if (coverModel != null) {
                covers.add(coverModel);
              }
            }
          }
        }

        for (String zoneName in roonPlayouts.keys) {
          CoverModel? coverModel = getRoonCoverModel(
            channels: channels,
            zoneName: zoneName,
            zone: roonPlayouts[zoneName],
            idle: true,
          );
          if (coverModel != null) {
            covers.add(coverModel);
          }
        }

        for (String serverName in webPlayouts.keys) {
          List<dynamic> zones = webPlayouts[serverName];
          for (dynamic zone in zones) {
            if (zone != null) {
              String zoneName = '$serverName-${zone['zone']}';

              CoverModel? coverModel = getWebCoverModel(
                channels: channels,
                zoneName: zoneName,
                zone: zone,
                idle: true,
                showWebCoverNotRunning: showWebCoverNotRunning,
              );
              if (coverModel != null) {
                covers.add(coverModel);
              }
            }
          }
        }
      }
    }

    return covers;
  }

  String? getFirstDeviceConnectedIp({
    required String? activeDeviceIp,
    required Map<String, dynamic>? info,
    required Map<String, bool> connected,
  }) {
    if (info == null || info.keys.isEmpty) {
      return null;
    }

    if (activeDeviceIp != null &&
        connected.containsKey(activeDeviceIp) &&
        connected[activeDeviceIp] == true) {
      return activeDeviceIp;
    }

    for (String ip in info.keys) {
      if (connected.containsKey(ip) && connected[ip] == true) {
        return ip;
      }
    }

    return info.keys.first;
  }

  TextEditingController getSearchController({required String type}) =>
      controllerSearch[type]!;

  String getPrettyJSONString(Map<String, dynamic> jsonObject) {
    JsonEncoder encoder = const JsonEncoder.withIndent("     ");
    String jsonStr = encoder.convert(jsonObject);

    return jsonStr;
  }

  void setPollingTimer() {
    debugPrintAppCycleResume(
      text:
          'setPollingTimer => pollingIntervalInSeconds: $pollingIntervalInSeconds => start',
    );

    timer = Timer.periodic(Duration(seconds: pollingIntervalInSeconds), (
      Timer timer,
    ) {
      debugPrintAppCycleResume(
        text:
            'pollingTimer timeout => searching (idle: ${state.devices.isEmpty})',
      );
      searching(idle: state.devices.isEmpty);
    });
  }

  String getNumberFieldErrorMessage({
    required String value,
    required Map<String, dynamic> translations,
  }) {
    if (value == '') {
      return translations['configNumberFieldEmptyError'] ??
          'Number field cannot be empty';
    }
    return translations['configNumberFieldRangeError'] ??
        'Number field is out of valid range';
  }

  String getFieldErrorMessage({
    required String value,
    required String type,
    required Map<String, dynamic> translations,
  }) {
    if (type.startsWith('int')) {
      return getNumberFieldErrorMessage(
        value: value,
        translations: translations,
      );
    }

    if (value == '') {
      return translations['configTextFieldEmptyError'] ??
          'Text field cannot be empty';
    }

    if (type.startsWith('url') && !validateUrl(text: value, type: type)) {
      return translations['configTextFieldUrlInvalidError'] ?? 'Url is invalid';
    }

    if (type.startsWith('string(')) {
      List<String> minMax = type.substring(7, type.length - 1).split(',');
      int? min = int.tryParse(minMax[0]);
      int? max = int.tryParse(minMax[1]);
      if (min != null &&
          max != null &&
          (value.length < min || value.length > max)) {}
      return translations['configTextFieldRangeError'] ??
          'Text field is out of valid range';
    }

    return translations['configTextFieldJsonError'] ??
        'Text field has no valid Json';
  }

  Future<Display> getPrimaryDisplay() async =>
      primaryDisplay ??= await screenRetriever.getPrimaryDisplay();

  Future<void> windowResizeToFullWidthAndMinimumHeight({
    required Size minDesktopSize,
  }) async {
    Display primaryDisplay = await getPrimaryDisplay();
    Size newSize = Size(
      primaryDisplay.size.width - 8,
      minDesktopSize.height + 10,
    );

    await windowManager.setAlignment(Alignment.topLeft);
    windowManager.setSize(newSize, animate: true);
  }

  Future<void> windowResize({required Size size, Offset? position}) async {
    Size newSize = Size(size.width, size.height);

    if (position != null) {
      await windowManager.setPosition(position);
    }
    windowManager.setSize(newSize, animate: true);
  }

  String decompressZlib(Uint8List data) =>
      utf8.decode(ZLibCodec().decode(data));

  List<String> getFilteredDevices() {
    if (state.devices.isEmpty) {
      return [];
    }

    return state.devices
        .where(
          (String el) =>
              state.info.containsKey(el) &&
              (state.info[el]['name'] as String).toLowerCase().contains(
                (state.searchFilter['main'] as String).toLowerCase(),
              ),
        )
        .toList()
      ..sort(
        (String a, String b) =>
            state.info.containsKey(a) &&
                (state.info[a] as Map).containsKey('name')
            ? (state.info[a]['name'] as String).toLowerCase().compareTo(
                (state.info[b]['name'] as String).toLowerCase(),
              )
            : a.compareTo(b),
      );
  }

  String getConfigFieldLabel({
    required Map<String, dynamic> translations,
    required ConfigDefinitionItem fieldDefinition,
    required String fieldType,
  }) {
    String label =
        (translations['config']?[fieldDefinition.name] ??
        fieldDefinition.label);
    if (!fieldType.startsWith('list') &&
        fieldType != 'list' &&
        fieldType != 'keyValItems') {
      label += (fieldDefinition.unit != ''
          ? ' (${translations['config']?[fieldDefinition.unit] ?? fieldDefinition.unit})'
          : '');
    }

    return label;
  }

  void setConfigExpandables({required ConfigDefinition defs}) {
    Map<String, bool> tileExpanded = {};
    for (ConfigDefinitionArea area in defs.area) {
      tileExpanded[area.name] = false;
      if (area.name == 'LANGUAGE') {
        for (ConfigDefinitionItem fieldDefinition in area.items) {
          if (!tileExpanded.containsKey('KEYBOARD') &&
              fieldDefinition.name.contains('keyb')) {
            tileExpanded['KEYBOARD'] = false;
            break;
          }
        }
      }
    }

    setTilesExpanded(tileExpanded: tileExpanded);
  }

  List<Widget> getConfigFormFields({
    required BuildContext context,
    required Map<String, dynamic> translations,
    required Map fieldValues,
    required ConfigDefinition defs,
    required String ip,
    required void Function({
      required String areaName,
      required String fieldName,
      required dynamic value,
    })
    updateFieldValues,
  }) {
    List<Widget> widgets = [];
    Map<String, ConfigDefinitionArea> expandables = {};
    for (ConfigDefinitionArea area in defs.area) {
      expandables[area.name] = area;
      if (area.name == 'LANGUAGE') {
        for (ConfigDefinitionItem fieldDefinition in area.items) {
          if (!expandables.containsKey('KEYBOARD') &&
              fieldDefinition.name.contains('keyb')) {
            expandables['KEYBOARD'] = area;
            break;
          }
        }
      }
    }

    for (String expandableLabel in expandables.keys) {
      ConfigDefinitionArea area = expandables[expandableLabel]!;

      List<Widget> fields = [];

      for (ConfigDefinitionItem fieldDefinition in area.items) {
        if (expandableLabel == 'LANGUAGE' &&
            fieldDefinition.name.contains('keyb')) {
          continue;
        }
        if (expandableLabel == 'KEYBOARD' &&
            !fieldDefinition.name.contains('keyb')) {
          continue;
        }
        String? fieldType = getFieldType(fieldDefinition: fieldDefinition);
        if (fieldType != null && fieldDefinition.editable == true) {
          if (kDebugMode) {
            debugPrint(
              'area: ${area.name}, field: ${fieldDefinition.name}, value: ${fieldValues[area.name][fieldDefinition.name]}, fieldType: $fieldType',
            );
          }

          Widget? widgetField;

          String label = getConfigFieldLabel(
            translations: translations,
            fieldDefinition: fieldDefinition,
            fieldType: fieldType,
          );
          if (expandableLabel == 'KEYBOARD') {
            label = label
                .replaceFirst('Keyboard', translations['config']['Keyboard'])
                .replaceFirst('Row', '${translations['config']['Row']} ');
          }

          if (fieldType == 'text' && fieldDefinition.type.options != null) {
            widgetField = Padding(
              padding: const EdgeInsets.symmetric(vertical: 6.0),
              child: SelectBox(
                translations: translations,
                aligned: 'horizontal',
                label: label,
                showValue: true,
                inRow: false,
                noVerticalSpace: false,
                readOnly: false,
                selected: fieldValues[area.name][fieldDefinition.name]
                    .toString(),
                options: fieldDefinition.type.options!.toMap(),
                onChanged: (String? value) {
                  try {
                    updateFieldValues(
                      areaName: area.name,
                      fieldName: fieldDefinition.name,
                      value: value!,
                    );
                  } catch (e) {
                    updateFieldValues(
                      areaName: area.name,
                      fieldName: fieldDefinition.name,
                      value: '',
                    );
                  }
                },
              ),
            );
          }
          if (fieldType == 'text' && fieldDefinition.type.options == null) {
            widgetField = Padding(
              padding: const EdgeInsets.symmetric(vertical: 6.0),
              child: EditableSinglelineText(
                translations: translations,
                inputType: TextInputType.text,
                noCounter: true,
                label: label,
                text: fieldValues[area.name][fieldDefinition.name],
                filter: (String text) {
                  if (text == '') {
                    updateFieldValues(
                      areaName: area.name,
                      fieldName: fieldDefinition.name,
                      value: '',
                    );
                  }
                  return text;
                },
                errorMessageHandler: (String newValue) {
                  return getFieldErrorMessage(
                    value: newValue,
                    type: fieldDefinition.type.type,
                    translations: translations,
                  );
                },
                validation: (String text) =>
                    fieldDefinition.noValidation == true
                    ? true
                    : validateText(
                        text: text,
                        fieldDefinition: fieldDefinition,
                        type: fieldDefinition.type.type,
                      ),
                onChanged: (value) {
                  updateFieldValues(
                    areaName: area.name,
                    fieldName: fieldDefinition.name,
                    value: value,
                  );
                },
              ),
            );
          }
          if (fieldType == 'multiline-text') {
            widgetField = Padding(
              padding: const EdgeInsets.only(
                top: 6.0,
                bottom: 6.0,
                right: 16.0,
              ),
              child: EditableMultilineText(
                translations: translations,
                label: label,
                maxLines: 6,
                placeholder:
                    translations['pleaseTypeSettingPlaceholder'] ??
                    'Please insert secret here',
                text: fieldValues[area.name][fieldDefinition.name],
                filter: (String text) {
                  if (text == '') {
                    updateFieldValues(
                      areaName: area.name,
                      fieldName: fieldDefinition.name,
                      value: '',
                    );
                  }
                  return text;
                },
                errorMessageHandler: (String newValue) {
                  return getFieldErrorMessage(
                    value: newValue,
                    type: fieldDefinition.type.type,
                    translations: translations,
                  );
                },
                validation: (String text) =>
                    fieldDefinition.noValidation == true
                    ? true
                    : validateText(
                        text: text,
                        fieldDefinition: fieldDefinition,
                        type: fieldDefinition.type.type,
                      ),
                onChanged: (value) {
                  updateFieldValues(
                    areaName: area.name,
                    fieldName: fieldDefinition.name,
                    value: value,
                  );
                },
              ),
            );
          }
          if (fieldType == 'int' && fieldDefinition.type.options != null) {
            widgetField = Padding(
              padding: const EdgeInsets.symmetric(vertical: 6.0),
              child: SelectBox(
                translations: translations,
                aligned: 'horizontal',
                label: label,
                inRow: false,
                showValue: true,
                noVerticalSpace: false,
                readOnly: false,
                selected: fieldValues[area.name][fieldDefinition.name]
                    .toString(),
                options: fieldDefinition.type.options!.toMap(),
                onChanged: (String? value) {
                  try {
                    updateFieldValues(
                      areaName: area.name,
                      fieldName: fieldDefinition.name,
                      value: int.parse(value!),
                    );
                  } catch (e) {
                    updateFieldValues(
                      areaName: area.name,
                      fieldName: fieldDefinition.name,
                      value: '',
                    );
                  }
                },
              ),
            );
          }
          if (fieldType == 'int' && fieldDefinition.type.options == null) {
            widgetField = Padding(
              padding: const EdgeInsets.symmetric(vertical: 6.0),
              child: EditableSinglelineText(
                translations: translations,
                inputType: TextInputType.number,
                formatters: [FilteringTextInputFormatter.digitsOnly],
                noCounter: true,
                label: label,
                text: fieldValues[area.name][fieldDefinition.name].toString(),
                filter: (String text) {
                  if (text == '') {
                    updateFieldValues(
                      areaName: area.name,
                      fieldName: fieldDefinition.name,
                      value: '',
                    );
                  }
                  return text;
                },
                errorMessageHandler: (String newValue) {
                  return getFieldErrorMessage(
                    value: newValue,
                    type: fieldType,
                    translations: translations,
                  );
                },
                validation: (String text) {
                  int? num = int.tryParse(text);
                  if (num == null) {
                    return false;
                  }
                  return validateNumber(
                    num: num,
                    type: fieldDefinition.type.type,
                  );
                },
                onChanged: (value) {
                  try {
                    updateFieldValues(
                      areaName: area.name,
                      fieldName: fieldDefinition.name,
                      value: int.parse(value),
                    );
                  } catch (e) {
                    updateFieldValues(
                      areaName: area.name,
                      fieldName: fieldDefinition.name,
                      value: '',
                    );
                  }
                },
              ),
            );
          }
          if (fieldType == 'bool') {
            widgetField = Padding(
              padding: const EdgeInsets.only(
                top: 6.0,
                bottom: 6.0,
                right: 10.0,
              ),
              child: SwitchButton(
                label: label,
                enabled: fieldValues[area.name][fieldDefinition.name],
                onChanged: (value) {
                  updateFieldValues(
                    areaName: area.name,
                    fieldName: fieldDefinition.name,
                    value: value,
                  );
                },
              ),
            );
          }
          if (fieldType.startsWith('listItems')) {
            List<dynamic> json = jsonDecode(
              (fieldValues[area.name][fieldDefinition.name] as String)
                  .replaceSpecialTagsWithQuotes(),
            );
            widgetField = ListItems(
              label: label,
              fieldValues: json,
              predefinedLength: fieldType.endsWith('PredefinedLength'),
              onChanged: (String value) {
                updateFieldValues(
                  areaName: area.name,
                  fieldName: fieldDefinition.name,
                  value: value,
                );
              },
            );
          }
          if (fieldType == 'keyValItems') {
            Map<String, dynamic> json = jsonDecode(
              (fieldValues[area.name][fieldDefinition.name] as String)
                  .replaceAll("'", '"'),
            );
            widgetField = KeyValItems(
              label: label,
              fieldValues: json,
              onChanged: (String value) {
                updateFieldValues(
                  areaName: area.name,
                  fieldName: fieldDefinition.name,
                  value: value,
                );
              },
            );
          }
          if (fieldType == 'list') {
            List<dynamic> json = jsonDecode(
              (fieldValues[area.name][fieldDefinition.name] as String)
                  .replaceAll("'", '"'),
            );
            widgetField = MapListItems(
              label: label,
              fieldDefinition: fieldDefinition,
              fieldValues: json,
              onChanged: (String value) {
                updateFieldValues(
                  areaName: area.name,
                  fieldName: fieldDefinition.name,
                  value: value,
                );
              },
            );
          }
          if (widgetField != null) {
            if (fieldDefinition.link != '') {
              fields.add(
                Row(
                  mainAxisSize: MainAxisSize.max,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: widgetField),
                    Padding(
                      padding: EdgeInsets.only(
                        top: Globals.inMacosStyle()
                            ? 37.0
                            : Globals.inIosStyle() || Platform.isWindows
                            ? 36
                            : 34.0,
                        right: 16.0,
                      ),
                      child: IconButtonElement(
                        label:
                            translations['openLinkButtonText'] ?? 'open link',
                        noBackground: false,
                        withCircle: false,
                        readOnly:
                            ((fieldDefinition.link == '*'
                                        ? fieldValues[area.name][fieldDefinition
                                              .name]
                                        : fieldDefinition.link.toString())
                                    as String)
                                .isEmpty ||
                            !isURL(
                              (fieldDefinition.link == '*'
                                      ? fieldValues[area.name][fieldDefinition
                                            .name]
                                      : fieldDefinition.link.toString())
                                  as String,
                              requireTld: true,
                              requireProtocol: true,
                            ),
                        size: 30,
                        icon: Icon(Icons.link, color: Colors.white, size: 12),
                        onPressed:
                            ((fieldDefinition.link == '*'
                                        ? fieldValues[area.name][fieldDefinition
                                              .name]
                                        : fieldDefinition.link.toString())
                                    as String)
                                .isNotEmpty
                            ? () async {
                                final Uri url = Uri.parse(
                                  fieldDefinition.link == '*'
                                      ? fieldValues[area.name][fieldDefinition
                                            .name]
                                      : fieldDefinition.link.toString(),
                                );
                                if (!await launchUrl(
                                  url,
                                  mode: LaunchMode.externalApplication,
                                )) {
                                  if (kDebugMode) {
                                    debugPrint('Could not launch url: $url');
                                  }
                                }
                              }
                            : () {},
                      ),
                    ),
                  ],
                ),
              );
            } else {
              fields.add(widgetField);
              if (fieldDefinition.name == 'enable_spotify_connect') {
                widgetField = Padding(
                  key: ValueKey(
                    'resetSpotifyTokens-${state.resetSpotifyTokens}',
                  ),
                  padding: const EdgeInsets.only(left: 15.0, bottom: 15.0),
                  child: Row(
                    mainAxisSize: MainAxisSize.max,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      IconTextButtonElement(
                        onMacAsText: true,
                        icon: Padding(
                          padding: EdgeInsets.symmetric(vertical: 8.0),
                          child: Icon(
                            state.resetSpotifyTokens
                                ? Icons.done
                                : Icons.logout,
                            color: Colors.white,
                            size: 20.0,
                          ),
                        ),
                        label: getResetSpotifyTokensLabel(ip: ip),
                        onPressed: () async {
                          resetSpotifyTokens(ip: ip);
                        },
                      ),
                    ],
                  ),
                );
                fields.add(widgetField);
              }
            }
          }
        }
      }
      Widget widgetArea = Card(
        shape: RoundedRectangleBorder(borderRadius: Globals.borderRadius()),
        color: ColorDefs.windowBackgroundColor(context: context),
        child: ExpansionTile(
          initiallyExpanded: state.tileExpanded[expandableLabel] ?? false,
          enableFeedback: true,
          title: Headline(
            text: translations['config']?[expandableLabel] ?? expandableLabel,
          ),
          trailing: Icon(
            state.tileExpanded[expandableLabel] == true
                ? Icons.arrow_drop_up
                : Icons.arrow_drop_down,
          ),
          children: fields,
          onExpansionChanged: (bool expanded) {
            setTileExpanded(name: expandableLabel, expanded: expanded);
          },
        ),
      );
      widgets.add(widgetArea);
    }

    return widgets;
  }

  Map<String, String> generateDeviceOptions({
    required List<String> devices,
    required Map<String, dynamic> infos,
  }) {
    Map<String, String> options = {};

    for (String ip in devices) {
      String name = infos[ip]['name'];
      bool isCoverPlayer = infos[ip]['display_cover'];
      if (!isCoverPlayer) {
        options.putIfAbsent(name, () => ip);
      }
    }

    return options;
  }

  Map<String, String> generateZoneSelectionOptionsAndPreselect({
    required Map<String, dynamic> info,
    required String? controlId,
    required void Function({required String zoneId}) setZoneId,
  }) {
    Map<String, String> options = {};

    if (info == {}) {
      return {};
    }

    Map<String, dynamic> channels = info['channels'];

    if (info['control_id'] != null) {
      if (controlId == null && info['control_id'] != null) {
        controlId = info['control_id'];
      }

      if (controlId != null && channels.containsKey(controlId)) {
        if (channels[controlId] == 'webserver' ||
            channels[controlId] == 'spotifyconnect') {
          setZoneId(zoneId: controlId);
        } else {
          setZoneId(zoneId: channels[controlId]!);
        }
      }
    }

    Map<String, String> roonOptions = {};
    for (String key in channels.keys) {
      if (channels[key] != 'webserver' && channels[key] != 'spotifyconnect') {
        String zoneName = channels[key]!;
        if ((info['roon_playouts'] as Map).containsKey(zoneName)) {
          roonOptions.putIfAbsent(zoneName, () => key);
        }
      }
    }
    options.addAll(
      Map.fromEntries(
        roonOptions.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
      ),
    );

    Map<String, String> webOptions = {};
    for (String key in channels.keys) {
      if (channels[key] == 'webserver' || channels[key] == 'spotifyconnect') {
        List<String> controlIdParts = key.split('-');
        String serverName = controlIdParts[0];
        String zoneName = controlIdParts[1];
        if (info['web_playouts'][serverName] != null) {
          List<dynamic> zones = info['web_playouts'][serverName];
          Map<String, dynamic>? zone = zones.firstWhereOrNull(
            (dynamic el) => (el['zone'] as String) == zoneName,
          );
          if (zone != null) {
            webOptions.putIfAbsent(key, () => channels[key]);
          }
        }
      }
    }
    options.addAll(
      Map.fromEntries(
        webOptions.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
      ),
    );

    return options;
  }

  Map<String, dynamic> getZoneDataForControlId({
    required Map<String, dynamic> info,
    required String? controlId,
    required bool isRadio,
  }) {
    Map<String, dynamic>? zone;

    if (info == {}) {
      return {"zone": {}, "isRadio": isRadio};
    }

    Map<String, dynamic> channels = info['channels'];
    int position = 0;

    if (controlId != null &&
        controlId.isNotEmpty &&
        channels.keys.contains(controlId)) {
      if (channels[controlId] == 'webserver' ||
          channels[controlId] == 'spotifyconnect') {
        List<String> controlIdParts = controlId.split('-');
        String serverName = controlIdParts[0];
        String zoneName = controlIdParts[1];
        if (info['web_playouts'][serverName] != null) {
          List<dynamic> zones = info['web_playouts'][serverName];
          zone = zones.firstWhereOrNull(
            (dynamic el) => (el['zone'] as String) == zoneName,
          );

          if (zone != null) {
            position = info['playpositions'][controlId] ?? 0;
            zone['server'] = serverName;
            isRadio =
                zone['zone'] == 'Apple Music' &&
                zone['sourcetype'] == 'stream' &&
                zone['position'] ==
                    '0'; // if this is a radio stream, set this prop to true (at the moment a radio stream is recognized by sourcetype is stream and playpos is 0, because playpos is not counting on radio streams)
            zone['is_radio'] = isRadio;
            if (kDebugMode) {
              debugPrint(
                'zone: ${zone['zone']}, sourcetype: ${zone['sourcetype']}, playpos: ${zone['position']} => is_radio: $isRadio',
              );
            }
          }
        }
      } else {
        String zoneName = channels[controlId];
        if (info['roon_playouts'][zoneName] != null) {
          zone = info['roon_playouts'][zoneName];
          if (zone != null) {
            position = info['playpositions'][controlId] ?? 0;
            zone['zone'] = zoneName;
            zone['server'] = 'roon';
            isRadio = zone['total'] == null;
            zone['is_radio'] = isRadio;
          }
        }
      }
    }

    return {"zone": zone, "position": position, "isRadio": isRadio};
  }

  Map<String, dynamic> updateZoneDataForControlId({
    required Map<String, dynamic> info,
    required String? controlId,
    required String key,
    required String value,
  }) {
    Map<String, dynamic> channels = info['channels'];

    if (controlId != null &&
        controlId.isNotEmpty &&
        channels.keys.contains(controlId)) {
      if (channels[controlId] == 'webserver' ||
          channels[controlId] == 'spotifyconnect') {
        List<String> controlIdParts = controlId.split('-');
        String serverName = controlIdParts[0];
        String zoneName = controlIdParts[1];
        if (info['web_playouts'][serverName] != null) {
          List<dynamic> zones = info['web_playouts'][serverName];
          int zoneIndex = zones.indexWhere(
            (dynamic el) => (el['zone'] as String) == zoneName,
          );

          if (zoneIndex != -1) {
            info['web_playouts'][serverName][zoneIndex][key] =
                value; // update key value
          }
        }
      } else {
        String zoneName = channels[controlId];
        if (info['roon_playouts'][zoneName] != null) {
          if (info['roon_playouts'][zoneName] != null) {
            info['roon_playouts'][zoneName][key] = value;
          }
        }
      }
    }

    return info;
  }

  String replaceIllegalCharsInTickerString({
    required String ip,
    required bool verticalOutput,
    required bool verticalTickerActive,
    required String str,
    bool replaceActiveZoneMarker = false,
  }) {
    if (state.config.containsKey(ip)) {
      Map<String, dynamic> language = state.config[ip]['LANGUAGE'] ?? {};
      Map<String, dynamic> messages = language['messages'] != null
          ? jsonDecode(language['messages'].replaceAll("'", '"'))
          : {};

      if (str.length > 1 && verticalOutput == true && !verticalTickerActive) {
        // && str.startsWith('[') && str.endsWith(']')
        try {
          Map<String, dynamic> strMap = repairJson(
            str.replaceAll("'", '"'),
            logging: true,
          );
          List<String> strList = List<String>.from(strMap['data']);
          List<String> strListFixed = [];
          for (int idx = 0; idx < strList.length; idx++) {
            if ((strList[idx].startsWith('${messages['Source']}:') ||
                    strList[idx].startsWith('${messages['time']}:') ||
                    strList[idx].startsWith('${messages['Weather']}:')) &&
                strList[idx - 1] != '' &&
                strList[idx - 1] !=
                    language['playing_headline'].replaceAll('ö', 'oe')) {
              strListFixed.add('');
            }
            strListFixed.add(strList[idx]);
          }
          for (int idx = 0; idx < strListFixed.length; idx++) {
            if (strListFixed[idx] == '') {
              strListFixed[idx] = ' // ';
            } else if (strListFixed[idx] ==
                language['playing_headline'].replaceAll('ö', 'oe')) {
              strListFixed[idx] = '${strListFixed[idx]}:';
            } else if (strListFixed[idx].startsWith('${messages['Source']}:')) {
              strListFixed[idx] = '${strListFixed[idx]},';
            } else if (strListFixed[idx].length > 1 &&
                strListFixed[idx].substring(0, 1) != 'a' &&
                strListFixed[idx].substring(0, 1) != 'o' &&
                strListFixed[idx].substring(0, 1) != '<' &&
                strListFixed[idx].substring(1, 2) == ' ') {
              strListFixed[idx] = "'${strListFixed[idx]}";
            }
          }
          str = strListFixed.join(
            ' ',
          ); // maybe troublemaker (should be replaced in python part on device)
          str = str
              .replaceAll('< ', ', ')
              .replaceAll(' >', ': ')
              .replaceAll(' , ', ', ')
              .replaceAll('  ', ' ');
        } catch (e) {
          if (kDebugMode) {
            debugPrint(
              "MainBloc/replaceIllegalCharsInTickerString => Failed to repair JSON.\nError: ${e.toString()}",
            );
          }
        }
      }
    }

    if (replaceActiveZoneMarker) {
      str = str.replaceAll('[*]', '\u2736');
      str = str.replaceAll('=>', '\u2794 '); // alternatives: 279D, 2B62, 23F5
    }

    return str;
  }

  List<dynamic> getScrollDelayMinMax({
    required String ip,
    required bool verticalOutput,
    required bool verticalTickerActive,
  }) {
    int defaultDelay = 20;
    int scrollDelayMin = 10;
    int scrollDelayMax = 200;
    double sliderDefaultValue = 0.5;

    if (!state.config.containsKey(ip)) {
      return [defaultDelay, scrollDelayMin, scrollDelayMax, sliderDefaultValue];
    }

    String ledScrollDefinitionName = verticalOutput && verticalTickerActive
        ? 'led_vertical_scroll_delay'
        : 'led_scroll_delay';
    defaultDelay = int.parse(
      state.config[ip]['SYSTEM'][ledScrollDefinitionName],
    );

    if (state.definitions.containsKey(ip)) {
      ConfigDefinitionItem? item = state.definitions[ip]!.area
          .firstWhere((el) => el.name == 'SYSTEM')
          .items
          .firstWhereOrNull((el) => el.name == ledScrollDefinitionName);

      if (item != null) {
        String type = item.type.type;
        List<String> typeParts = type
            .replaceFirst('int(', '')
            .replaceAll(')', '')
            .split(',');
        scrollDelayMin = int.parse(typeParts[0]);
        scrollDelayMax = int.parse(typeParts[1]);
      } else {
        scrollDelayMin =
            12; // default fallback value for coverplayer which has no matching SYSTEM definition
        scrollDelayMax = ledScrollDefinitionName == 'led_scroll_delay'
            ? 50
            : 200; // default fallback value for coverplayer which has no matching SYSTEM definition
        if (kDebugMode) {
          debugPrint(
            'getScrollDelayMinMax => get scrollDelayMin and scrollDelayMax fallback values',
          );
        }
      }

      if (!verticalOutput) {
        scrollDelayMin =
            4; // extend delay range with smaller delay for apps own ticker
      }

      sliderDefaultValue =
          Globals.sliderMaxValue -
          ((Globals.sliderMaxValue - Globals.sliderMinValue) /
              (scrollDelayMax - scrollDelayMin) *
              (defaultDelay - scrollDelayMin));
      // debugPrint(
      //     'getScrollDelayMinMax => sliderDefaultValue: $sliderDefaultValue, scrollDelayMin: $scrollDelayMin, scrollDelayMax: $scrollDelayMax, defaultDelay: $defaultDelay, dotsPerSecond: ${1000 / defaultDelay}');
    } else {
      scrollDelayMin =
          12; // default fallback value for coverplayer which has no matching SYSTEM definition
      scrollDelayMax = ledScrollDefinitionName == 'led_scroll_delay'
          ? 50
          : 200; // default fallback value for coverplayer which has no matching SYSTEM definition
      if (kDebugMode) {
        debugPrint(
          'getScrollDelayMinMax => get scrollDelayMin and scrollDelayMax fallback values',
        );
      }
    }

    return [defaultDelay, scrollDelayMin, scrollDelayMax, sliderDefaultValue];
  }

  List<dynamic> getPixelsPerSecond({
    required String ip,
    required bool isScrollMatrixPage,
    required bool verticalOutput,
    required bool verticalTickerActive,
    required bool ledTickerActive,
    required double fontSize,
    required double ledSize,
    required double sliderValue,
  }) {
    final double verticalFontFactor = 1.0;
    final double horizontalFontFactor = 1.3;
    final double pixelsPerSecondVerticalFontFactor = 1.0;
    final double pixelsPerSecondHorizontalFontFactor = isScrollMatrixPage
        ? 3.0
        : 2.3;

    List<dynamic> list = getScrollDelayMinMax(
      ip: ip,
      verticalOutput: verticalOutput,
      verticalTickerActive: verticalTickerActive,
    );
    int defaultDelay = list[0];
    int scrollDelayMin = list[1];
    int scrollDelayMax = list[2];
    double sliderDefaultValue = list[3];
    if (kDebugMode) {
      debugPrint(
        'speedcheck => getPixelsPerSecond ip: $ip, verticalOutput: $verticalOutput, defaultDelay: $defaultDelay, scrollDelayMin: $scrollDelayMin, scrollDelayMax: $scrollDelayMax, sliderDefaultValue: $sliderDefaultValue',
      );
    }

    double sliderFactor = 1 - 1 / Globals.sliderMaxValue * sliderValue;
    double scrollDelay =
        scrollDelayMin + ((scrollDelayMax - scrollDelayMin) * sliderFactor);
    double dotsPerSecond = 1000 / scrollDelay;
    double ledCharsPerSecond =
        dotsPerSecond /
        8 *
        (verticalOutput && verticalTickerActive
            ? verticalFontFactor
            : horizontalFontFactor); // approximately on LED matrix

    double pixelsPerSecond = 8;

    if (ledTickerActive) {
      pixelsPerSecond = dotsPerSecond;
    } else {
      pixelsPerSecond =
          ledCharsPerSecond *
          fontSize /
          (verticalOutput && verticalTickerActive
              ? pixelsPerSecondVerticalFontFactor
              : pixelsPerSecondHorizontalFontFactor);
    }

    if (kDebugMode) {
      debugPrint(
        'actual sliderValue: $sliderValue, scrollDelay: $scrollDelay, dotsPerSecond: $dotsPerSecond, ledCharsPerSecond:$ledCharsPerSecond, pixelsPerSecond: $pixelsPerSecond, fontSize: $fontSize, ledSize: $ledSize',
      );
    }

    return [
      defaultDelay,
      scrollDelayMin,
      scrollDelayMax,
      sliderDefaultValue,
      scrollDelay,
      pixelsPerSecond,
    ];
  }

  Future<void> sendExitNow() async {
    if (inAppVirtualDeviceIp.isNotEmpty) {
      String ip = inAppVirtualDeviceIp;
      debugPrint('sendExitNow to $ip');

      String url = 'http://$ip:$portRestServer/exit_now/';
      try {
        Uri uri = Uri.parse(url);

        http.Response response = await client.get(uri);
        if (response.statusCode == 200) {
          if (kDebugMode) {
            debugPrint('sendExitNow successfully done');
          }
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('sendExitNow error by access to $url: $e');
        }
      }
    }
  }

  String getResetSpotifyTokensLabel({required String ip}) {
    String label = '';
    if (Globals.inMacosStyle()) {
      label += '${state.resetSpotifyTokens ? '\u2713' : '\u21BB'} ';
    }
    label +=
        translations['spotifyConnectAuthReset'] ??
        'Renew Spotify Connect Authorization';

    return label;
  }

  // ==================== //
  // public event methods //
  // ==================== //

  void loadDefaults() {
    add(MainStateLoadDefaults());
  }

  void restartPollingTimer() {
    add(RestartPollingTimer());
  }

  void addWebSocketService({required String ip}) {
    add(AddWebSocketService(ip: ip));
  }

  void resetWebSocketServices() {
    add(ResetWebSocketServices());
  }

  void setIpRange({required String? ipStart, required String? ipEnd}) {
    add(SetIpRange(ipStart: ipStart, ipEnd: ipEnd));
  }

  void setLogMessage({required String msg}) {
    add(SetLogMessage(msg: msg));
  }

  void searching({bool? idle}) {
    add(Searching(idle: idle));
  }

  void getInfo({required String ip}) {
    add(GetInfo(ip: ip));
  }

  void getConfig({required String ip}) {
    add(GetConfig(ip: ip));
  }

  void getExitNow() {
    add(GetExitNow());
  }

  void updateStateConfig({
    required String ip,
    required Map<String, dynamic> config,
  }) {
    add(UpdateStateConfig(ip: ip, config: config));
  }

  void getLog({required String ip, required int hours}) {
    add(GetLog(ip: ip, hours: hours));
  }

  void setPing({required String ip, required bool ping}) {
    add(SetPing(ip: ip, ping: ping));
  }

  void setNotification({required String ip, required String message}) {
    add(SetNotification(ip: ip, message: message));
  }

  void removeNotification({required String ip, required String message}) {
    add(RemoveNotification(ip: ip, message: message));
  }

  void setSelectedDeviceIp({required String ip}) {
    add(SetSelectedDeviceIp(ip: ip));
  }

  void setRestartApproveMode({required bool enabled}) {
    add(SetRestartApproveMode(enabled: enabled));
  }

  void setConnected({required String ip, required bool connected}) {
    add(SetConnected(ip: ip, connected: connected));
  }

  void setTilesExpanded({required Map<String, bool> tileExpanded}) {
    add(SetTilesExpanded(tileExpanded: tileExpanded));
  }

  void setTileExpanded({required String name, required bool expanded}) {
    add(SetTileExpanded(name: name, expanded: expanded));
  }

  void applyPendingZoneSwitch({
    required String ip,
    required Map<String, dynamic> info,
    required bool ordered,
  }) {
    if (pendingZoneSwitches[ip]?.apply(info: info, ordered: ordered) == true) {
      pendingZoneSwitches.remove(ip);
    }
  }

  /// copy of the state info with a changed control_id for the given device
  Map<String, dynamic> infoWithControlId({
    required String ip,
    required dynamic controlId,
  }) => {
    ...state.info,
    ip: {...Map<String, dynamic>.from(state.info[ip]), 'control_id': controlId},
  };

  void zoneControl({
    required String ip,
    required String controlId,
    required String cmd,
    bool enable = false,
  }) {
    add(ZoneControl(ip: ip, controlId: controlId, cmd: cmd, enable: enable));
  }

  void setPlayPosition({
    required String ip,
    required String controlId,
    required Duration duration,
  }) {
    add(SetPlayPosition(ip: ip, controlId: controlId, duration: duration));
  }

  void resetSpotifyTokens({required String ip}) {
    if (kDebugMode) {
      debugPrint('resetSpotifyTokens => ip: $ip');
    }
    add(ResetSpotifyTokens(ip: ip));
  }

  void resetSpotifyTokensState() {
    if (kDebugMode) {
      debugPrint('resetSpotifyTokensState');
    }
    add(ResetSpotifyTokensState());
  }

  void setSpotifyAuthRedirectUrl({required String ip, required String url}) {
    if (kDebugMode) {
      debugPrint('setSpotifyAuthRedirectUrl => ip: $ip, url: $url');
    }
    add(SetSpotifyAuthRedirectUrl(ip: ip, url: url));
  }

  void setSearchFilter({required String type, required String filter}) {
    add(SetSearchFilter(type: type, filter: filter));
  }

  void disableListItemsRendering({required bool disable}) {
    add(DisableListItemsRendering(disable: disable));
  }

  void selectDeviceBefore({required String ip}) {
    add(SelectDeviceBefore(ip: ip));
  }

  void selectDeviceNext({required String ip}) {
    add(SelectDeviceNext(ip: ip));
  }

  void resetVirtualDeviceOnPingTimeout() {
    add(ResetVirtualDeviceOnPingTimeout());
  }

  void removeVirtualDeviceFromStateAndRestartApp() {
    add(RemoveVirtualDeviceFromStateAndRestartApp());
  }

  void removeVirtualDeviceFromState({required bool withSearching}) {
    add(RemoveVirtualDeviceFromState(withSearching: withSearching));
  }

  @override
  Future<void> close() {
    debugPrintAppCycleResume(
      text: 'close => cancel all timers and dispose websockets',
    );
    timer?.cancel();
    appLifeCycleResumeTimer?.cancel();
    virtualDeviceNotFoundOrSendDataTimeOutOnRestarTimer?.cancel();
    removeVirtualDeviceFromStateAndRestartTimer?.cancel();
    loadInfoRestartTimer?.cancel();
    getInfoRestartTimer?.cancel();
    virtualDevicePingCheckOnRestarTimer?.cancel();
    for (WebSocketService service in services) {
      service.dispose();
    }
    return super.close();
  }
}
