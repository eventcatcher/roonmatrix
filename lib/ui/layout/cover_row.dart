import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:roonmatrix/color_defs.dart';
import 'package:roonmatrix/data/main_repository.dart';
import 'package:roonmatrix/globals.dart';
import 'package:roonmatrix/model/cover_model.dart';
import 'package:roonmatrix/ui/layout/cover_widget.dart';
import 'package:roonmatrix/ui/layout/horizontal_scroll_button.dart';
import 'package:roonmatrix/ui/main/main_bloc.dart';

class CoverRow extends StatefulWidget {
  final GlobalKey<NavigatorState> navigatorKey;
  final GlobalKey<AnimatedListState> coverListKey;
  final MediaQueryData mediaQueryData;
  final Map<String, dynamic> translations;
  final Map<String, dynamic> info;
  final List<String> devices;
  final String? activeDeviceIp;
  final List<CoverModel> coverList;
  final bool coverRowDynamicSize;
  final bool miniPlayerAlwaysOnTop;
  final bool miniPlayerPreventCloseApp;
  final bool miniPlayerShowTextInfoOnTrackChange;
  final int miniPlayerTextInfoDuration;
  final bool showExportButton;
  final double? appBarHeight;
  final double itemListHeight;
  final Orientation orientation;
  final bool coverRowArtist;
  final bool coverRowAlbum;
  final bool coverRowTrack;
  final Size minDesktopSize;
  final Size standardDesktopSize;

  const CoverRow({
    super.key,
    required this.navigatorKey,
    required this.coverListKey,
    required this.mediaQueryData,
    required this.translations,
    required this.info,
    required this.devices,
    required this.activeDeviceIp,
    required this.coverList,
    required this.coverRowDynamicSize,
    required this.miniPlayerAlwaysOnTop,
    required this.miniPlayerPreventCloseApp,
    required this.miniPlayerShowTextInfoOnTrackChange,
    required this.miniPlayerTextInfoDuration,
    required this.showExportButton,
    required this.appBarHeight,
    required this.itemListHeight,
    required this.orientation,
    required this.coverRowArtist,
    required this.coverRowAlbum,
    required this.coverRowTrack,
    required this.minDesktopSize,
    required this.standardDesktopSize,
  });

  @override
  State<CoverRow> createState() => _CoverRowState();
}

class _CoverRowState extends State<CoverRow> {
  GlobalKey<NavigatorState> get navigatorKey => widget.navigatorKey;
  GlobalKey<AnimatedListState> get coverListKey => widget.coverListKey;
  MediaQueryData get mediaQueryData => widget.mediaQueryData;
  Map<String, dynamic> get translations => widget.translations;
  Map<String, dynamic> get info => widget.info;
  List<String> get devices => widget.devices;
  bool get coverRowDynamicSize => widget.coverRowDynamicSize;
  bool get miniPlayerAlwaysOnTop => widget.miniPlayerAlwaysOnTop;
  bool get miniPlayerPreventCloseApp => widget.miniPlayerPreventCloseApp;
  bool get miniPlayerShowTextInfoOnTrackChange =>
      widget.miniPlayerShowTextInfoOnTrackChange;
  int get miniPlayerTextInfoDuration => widget.miniPlayerTextInfoDuration;
  bool get showExportButton => widget.showExportButton;
  double? get appBarHeight => widget.appBarHeight;
  double get itemListHeight => widget.itemListHeight;
  Orientation get orientation => widget.orientation;
  bool get coverRowArtist => widget.coverRowArtist;
  bool get coverRowAlbum => widget.coverRowAlbum;
  bool get coverRowTrack => widget.coverRowTrack;
  Size get minDesktopSize => widget.minDesktopSize;
  Size get standardDesktopSize => widget.standardDesktopSize;

  final ScrollController scrollController = ScrollController();
  final int flexCoverRow = 1;

  late MainRepository mainRepository;
  late MainBloc mainBloc;
  late List<CoverModel> coverList;
  late String? activeDeviceIp;

  @override
  void initState() {
    super.initState();

    mainRepository = RepositoryProvider.of<MainRepository>(context);
    mainBloc = BlocProvider.of<MainBloc>(context);
    coverList = widget.coverList;
    activeDeviceIp = widget.activeDeviceIp;
  }

  @override
  void didUpdateWidget(CoverRow oldWidget) {
    super.didUpdateWidget(oldWidget);

    coverList = widget.coverList;
    activeDeviceIp = widget.activeDeviceIp;
  }

  Widget getCoverRow({required Map<String, dynamic> info}) {
    if (kDebugMode) {
      debugPrint(
        'CoverRow/getCoverRow => covers to display: ${coverList.length}',
      );
    }

    double coverSize = mainRepository.getCoverSize(
      viewData: View.of(context),
      mediaQueryData: mediaQueryData,
      coverRowDynamicSize: coverRowDynamicSize,
      showExportButton: showExportButton,
      appBarHeight: appBarHeight,
      itemListHeight: itemListHeight,
    );

    Widget coverRowList = AnimatedList(
      key: coverListKey,
      scrollDirection: Axis.horizontal,
      physics:
          const BouncingScrollPhysics(), // PageScrollPhysics <-- pagewide scrolling
      initialItemCount: coverList.length,
      controller: scrollController,
      itemBuilder: (context, index, animation) {
        final coverModelItem = coverList[index];

        // Stable key per zone: prevents the AnimatedList from reusing the
        // element (and AnimatedSwitcher state) of a removed item for the
        // item that moves into its slot afterwards.
        return SizeTransition(
          key: ValueKey('CoverRowItem-${coverModelItem.zoneName}'),
          sizeFactor: animation,
          axis: Axis.horizontal,
          child: AnimatedSwitcher(
            duration: Globals.coverSwitchAnimatedPresetDuration,
            transitionBuilder: Globals.coverSwitchAnimatedPreset,
            child: CoverWidget(
              // only the url: no cross-fade if the cover stays the same
              key: ValueKey('CoverWidget-${coverModelItem.coverUrl}'),
              navigatorKey: navigatorKey,
              translations: translations,
              devices: devices,
              activeDeviceIp: activeDeviceIp,
              coverModel: coverModelItem,
              coverSize: coverSize,
              coverRowDynamicSize: coverRowDynamicSize,
              miniPlayerAlwaysOnTop: miniPlayerAlwaysOnTop,
              miniPlayerPreventCloseApp: miniPlayerPreventCloseApp,
              miniPlayerShowTextInfoOnTrackChange:
                  miniPlayerShowTextInfoOnTrackChange,
              miniPlayerTextInfoDuration: miniPlayerTextInfoDuration,
              orientation: orientation,
              coverRowArtist: coverRowArtist,
              coverRowAlbum: coverRowAlbum,
              coverRowTrack: coverRowTrack,
              minDesktopSize: minDesktopSize,
              standardDesktopSize: standardDesktopSize,
            ),
          ),
        );
      },
    );

    return coverRowDynamicSize == true
        ? Expanded(
            flex: flexCoverRow,
            child: LayoutBuilder(
              builder: (context, constraints) {
                return Stack(
                  children: [
                    Container(
                      color: ColorDefs.coverRowBackgroundColor(
                        context: context,
                      ),
                      child: coverRowList,
                    ),
                    if (Globals.isDesktopDevice()) ...[
                      HorizontalScrollButton(
                        scrollController: scrollController,
                        width: constraints.maxWidth,
                        height: constraints.maxHeight,
                        isRight: false,
                      ),
                      HorizontalScrollButton(
                        scrollController: scrollController,
                        width: constraints.maxWidth,
                        height: constraints.maxHeight,
                        isRight: true,
                      ),
                    ],
                  ],
                );
              },
            ),
          )
        : ConstrainedBox(
            constraints: BoxConstraints(maxHeight: coverSize),
            child: Align(
              // flexible child
              alignment: Alignment.center,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return Column(
                    children: [
                      Flexible(
                        fit: FlexFit.loose,
                        child: Stack(
                          children: [
                            Container(
                              color: ColorDefs.coverRowBackgroundColor(
                                context: context,
                              ),
                              child: coverRowList,
                            ),
                            if (Globals.isDesktopDevice()) ...[
                              HorizontalScrollButton(
                                scrollController: scrollController,
                                width: constraints.maxWidth,
                                height: constraints.maxHeight,
                                isRight: false,
                              ),
                              HorizontalScrollButton(
                                scrollController: scrollController,
                                width: constraints.maxWidth,
                                height: constraints.maxHeight,
                                isRight: true,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          );
  }

  @override
  Widget build(BuildContext context) =>
      devices.isNotEmpty ? getCoverRow(info: info) : SizedBox();
}
