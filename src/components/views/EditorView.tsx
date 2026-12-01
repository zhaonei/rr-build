import { type RefObject, type PointerEvent as ReactPointerEvent, useEffect, useLayoutEffect, useRef, useState } from 'react';
import { useShallow } from 'zustand/react/shallow';
import clsx from 'clsx';
import { motion, AnimatePresence } from 'framer-motion';
import { useTranslation } from 'react-i18next';
import { useDroppable } from '@dnd-kit/core';

import Editor from '../panel/Editor';
import BottomBar from '../panel/BottomBar';
import Resizer from '../ui/Resizer';
import { MobilePanelSwitcher } from '../panel/PanelSwitcher';
import ClipBar from '../video/ClipBar';
import MobileDrawer from '../panel/MobileDrawer';
import MobileActionsPopover from '../panel/MobileActionsPopover';
import { BarChart3, MoreHorizontal } from 'lucide-react';

import { useEditorStore } from '../../store/useEditorStore';
import {
  DEFAULT_PORTRAIT_SPLIT,
  MAX_VIEWER_SHARE,
  MIN_VIEWER_WIDTH,
  clampPortraitSplit,
  isFilmstripDocked,
  usableActivePanel,
  useUIStore,
} from '../../store/useUIStore';
import { useLibraryStore } from '../../store/useLibraryStore';
import { useProcessStore } from '../../store/useProcessStore';
import { useLookEditable, useVideoKind } from '../../store/videoIntegration';
import { getImageFlag } from '../../utils/imageFlags';

import { ImageFile } from '../../types/library';
import { Orientation, Panel } from '../../types/ui';
import { ThumbnailAspectRatio } from '../../types/settings';

interface EditorViewProps {
  transformWrapperRef: RefObject<any>;
  wgpuBackgroundRef: RefObject<HTMLDivElement | null>;
  isResizing: boolean;
  layoutMode: 'compact' | 'wide' | 'full';
  isAndroid: boolean;
  compactEditorPanelHeight: number;
  compactEditorPanelCollapsedHeight: number;
  timelineMaxHeight: number;
  thumbnailAspectRatio: ThumbnailAspectRatio;
  sortedImageList: ImageFile[];
  createResizeHandler: (stateKey: string, startSize: number) => (e: ReactPointerEvent<HTMLDivElement>) => void;
  createResizeResetHandler: (stateKey: string) => () => void;
  handleBackToLibrary: () => void;
  handleEditorContextMenu: (...args: any) => void;
  handleThumbnailContextMenu: (...args: any) => void;
  handleMainLibraryContextMenu?: (...args: any) => void;
  handleImageClick: (...args: any) => void;
  handleClearSelection: () => void;
  handleCopyAdjustments: () => void;
  handlePasteAdjustments: () => void;
  handleRate: (...args: any) => void;
  handleZoomChange: (zoom: number) => void;
  handlePanelSelect: (panelId: any) => void;
  requestThumbnails: any;
  renderAppPanel: (panelId: any) => React.ReactNode;
  sidePanels?: React.ReactNode;
  leftPanels?: React.ReactNode;
  leftPanelOpen?: boolean;
  rightPanelOpen?: boolean;
}

const PORTRAIT_ASPECT = 9 / 16;

const columnDrag = (onMove: (x: number) => void) => (event: ReactPointerEvent<HTMLDivElement>) => {
  if (event.pointerType === 'mouse' && event.button !== 0) return;
  event.preventDefault();
  const handle = event.currentTarget;
  const root = document.documentElement.style;
  const previous = { cursor: root.cursor, userSelect: root.userSelect };
  handle.setPointerCapture(event.pointerId);
  root.cursor = 'col-resize';
  root.userSelect = 'none';
  const move = (moveEvent: PointerEvent) => onMove(moveEvent.clientX);
  const end = () => {
    root.cursor = previous.cursor;
    root.userSelect = previous.userSelect;
    handle.removeEventListener('pointermove', move);
    handle.removeEventListener('pointerup', end);
    handle.removeEventListener('pointercancel', end);
  };
  handle.addEventListener('pointermove', move);
  handle.addEventListener('pointerup', end);
  handle.addEventListener('pointercancel', end);
};

function FilmstripDropzone({ height }: { height: number }) {
  const { t } = useTranslation();
  const { setNodeRef, isOver } = useDroppable({ id: 'layout-bottom', data: { type: 'layout-bottom' } });

  return (
    <motion.div
      ref={setNodeRef}
      initial={{ opacity: 0 }}
      animate={{ opacity: 1 }}
      exit={{ opacity: 0 }}
      transition={{ duration: 0.25, ease: 'easeOut' }}
      className={clsx(
        'absolute inset-x-0 bottom-0 z-30 rounded-lg border-2 flex items-center justify-center transition-all duration-200 backdrop-blur-sm overflow-hidden',
        isOver
          ? 'scale-[0.98] border-transparent bg-accent/20 text-accent font-semibold'
          : 'border-dashed border-accent/40 bg-bg-secondary/60 text-text-secondary',
      )}
      style={{ height }}
    >
      <span className="text-xs uppercase tracking-wider pointer-events-none">
        {t('editor.switcher.tooltips.filmstrip')}
      </span>
    </motion.div>
  );
}

export default function EditorView({
  transformWrapperRef,
  wgpuBackgroundRef,
  isResizing,
  layoutMode,
  isAndroid,
  compactEditorPanelHeight,
  compactEditorPanelCollapsedHeight,
  timelineMaxHeight,
  thumbnailAspectRatio,
  sortedImageList,
  createResizeHandler,
  createResizeResetHandler,
  handleBackToLibrary,
  handleEditorContextMenu,
  handleThumbnailContextMenu,
  handleMainLibraryContextMenu,
  handleImageClick,
  handleClearSelection,
  handleCopyAdjustments,
  handlePasteAdjustments,
  handleRate,
  handleZoomChange,
  handlePanelSelect,
  requestThumbnails,
  renderAppPanel,
  sidePanels,
  leftPanels,
  leftPanelOpen = false,
  rightPanelOpen = true,
}: EditorViewProps) {
  const { selectedImage } = useEditorStore(
    useShallow((state) => ({
      selectedImage: state.selectedImage,
    })),
  );

  const {
    isFullScreen,
    isInstantTransition,
    uiVisibility,
    bottomPanelHeight,
    timelineHeight,
    timelineCollapsed,
    activePanel,
    isFilmstripInSidePanel,
    isDraggingFilmstrip,
    viewerWidth,
    portraitSplit,
    setUI,
  } = useUIStore(
    useShallow((state) => ({
      isFullScreen: state.isFullScreen,
      isInstantTransition: state.isInstantTransition,
      uiVisibility: state.uiVisibility,
      bottomPanelHeight: state.bottomPanelHeight,
      timelineHeight: state.timelineHeight,
      timelineCollapsed: state.timelineCollapsed,
      activePanel: usableActivePanel(state),
      isFilmstripInSidePanel: layoutMode === 'full' && isFilmstripDocked(state),
      isDraggingFilmstrip: state.activeLayoutDragItem === Panel.Filmstrip,
      viewerWidth: state.viewerWidth,
      portraitSplit: state.portraitSplit,
      setUI: state.setUI,
    })),
  );

  const { multiSelectedPaths, imageRatings, flag, isViewLoading } = useLibraryStore(
    useShallow((state) => ({
      multiSelectedPaths: state.multiSelectedPaths,
      imageRatings: state.imageRatings,
      flag: getImageFlag(state.imageList, selectedImage?.path),
      isViewLoading: state.isViewLoading,
    })),
  );

  const videoKind = useVideoKind();
  const hasVideoTimeline = videoKind === 'project';
  const hasClipBar = videoKind === 'clip';
  const isLookEditable = useLookEditable();
  const bottomHeight = hasVideoTimeline ? Math.min(timelineHeight, timelineMaxHeight) : bottomPanelHeight;
  const besideViewer = !!sidePanels && layoutMode !== 'compact';
  const gridRef = useRef<HTMLDivElement>(null);
  const leftRef = useRef<HTMLDivElement>(null);
  const panelsRef = useRef<HTMLDivElement>(null);
  const [gridHeight, setGridHeight] = useState(() => window.innerHeight);

  const [showActions, setShowActions] = useState(false);
  const [showHistogram, setShowHistogram] = useState(false);
  const actionsAnchorRef = useRef<HTMLButtonElement | null>(null);
  const [drawerHeight, setDrawerHeight] = useState<number | null>(compactEditorPanelCollapsedHeight);
  const [drawerMinHeight, setDrawerMinHeight] = useState(compactEditorPanelCollapsedHeight);

  useLayoutEffect(() => {
    const grid = gridRef.current;
    if (!besideViewer || !grid) return;
    const observer = new ResizeObserver(([entry]) => setGridHeight(entry.contentRect.height));
    observer.observe(grid);
    return () => observer.disconnect();
  }, [besideViewer]);

  const viewerColumn = `clamp(${MIN_VIEWER_WIDTH}px, ${viewerWidth ?? Math.round(gridHeight * PORTRAIT_ASPECT)}px, ${MAX_VIEWER_SHARE * 100}%)`;
  const leftOpen = !!leftPanels && leftPanelOpen;
  const panelColumns =
    leftOpen && rightPanelOpen
      ? `minmax(0, ${portraitSplit}fr) 0.5rem minmax(0, ${1 - portraitSplit}fr)`
      : leftOpen
        ? 'minmax(0, 1fr) 0px auto'
        : `${leftPanels ? 'auto' : '0px'} 0px minmax(0, 1fr)`;

  const dragSplit = columnDrag((x) => {
    const left = leftRef.current?.getBoundingClientRect();
    const panels = panelsRef.current?.getBoundingClientRect();
    if (!left || !panels || panels.right <= left.left) return;
    setUI({ portraitSplit: clampPortraitSplit((x - left.left) / (panels.right - left.left)) });
  });
  const dragViewer = columnDrag((x) => {
    const grid = gridRef.current?.getBoundingClientRect();
    if (!grid) return;
    const width = Math.min(Math.max(grid.right - x, MIN_VIEWER_WIDTH), grid.width * MAX_VIEWER_SHARE);
    setUI({ viewerWidth: Math.round(width) });
  });

  const { isCopied, isPasted } = useProcessStore(
    useShallow((state) => ({
      isCopied: state.isCopied,
      isPasted: state.isPasted,
    })),
  );

  const editorNode = (
    <Editor
      histogramOpen={showHistogram}
      onToggleHistogram={() => setShowHistogram((prev) => !prev)}
      onBackToLibrary={handleBackToLibrary}
      onContextMenu={handleEditorContextMenu}
      onImageSelect={handleImageClick}
      transformWrapperRef={transformWrapperRef}
      wgpuBackgroundRef={wgpuBackgroundRef}
    />
  );

  const editorBottomBarComponent = (
    <BottomBar
      filmstripHeight={bottomHeight}
      imageList={sortedImageList}
      imageRatings={imageRatings}
      isCopied={isCopied}
      isCopyDisabled={!selectedImage || !isLookEditable}
      isFilmstripVisible={hasVideoTimeline ? !timelineCollapsed : uiVisibility.filmstrip}
      isLoading={isViewLoading}
      isPasted={isPasted}
      isPasteDisabled={useEditorStore.getState().copiedAdjustments === null || !isLookEditable}
      isRatingDisabled={!selectedImage}
      isResizing={isResizing}
      multiSelectedPaths={multiSelectedPaths}
      onClearSelection={handleClearSelection}
      onContextMenu={handleThumbnailContextMenu}
      onEmptyAreaContextMenu={handleMainLibraryContextMenu}
      onCopy={handleCopyAdjustments}
      onOpenCopyPasteSettings={() => setUI({ isCopyPasteSettingsModalOpen: true })}
      onImageSelect={handleImageClick}
      onPaste={() => handlePasteAdjustments()}
      onRate={handleRate}
      onRequestThumbnails={requestThumbnails}
      onZoomChange={handleZoomChange}
      rating={imageRatings[selectedImage?.path || ''] || 0}
      flag={flag}
      selectedImage={selectedImage ?? undefined}
      showFilmstrip={layoutMode !== 'compact'}
      layoutMode={layoutMode}
      showZoomControls={!isAndroid && videoKind !== 'project'}
      thumbnailAspectRatio={thumbnailAspectRatio}
      totalImages={sortedImageList.length}
    />
  );

  const editorBottomBarNode = (
    <div
      className={clsx(
        'flex flex-col w-full overflow-hidden shrink-0',
        !isResizing && !isInstantTransition && 'transition-all duration-300 ease-in-out',
      )}
      style={{
        maxHeight: isFullScreen ? '0px' : hasVideoTimeline ? `${bottomHeight + 100}px` : '500px',
        opacity: isFullScreen ? 0 : 1,
        gridArea: besideViewer ? 'timeline' : undefined,
      }}
    >
      {layoutMode !== 'compact' &&
        (isFilmstripInSidePanel && !hasVideoTimeline ? (
          <div className="h-2 shrink-0" />
        ) : (
          <Resizer
            direction={Orientation.Horizontal}
            onMouseDown={createResizeHandler(hasVideoTimeline ? 'timeline' : 'bottom', bottomHeight)}
            onDoubleClick={createResizeResetHandler(hasVideoTimeline ? 'timeline' : 'bottom')}
          />
        ))}
      {editorBottomBarComponent}
    </div>
  );



  // Panel heights follow the tool's content: a crop is short, grading is tall. Collapsed, the sheet
  // sits at the tool dock's height so the photo keeps the screen.
  const PANEL_PREFERRED_HEIGHT: Partial<Record<Panel, number>> = {
    [Panel.Crop]: 240,
    [Panel.Presets]: 320,
    [Panel.Adjustments]: Math.round(gridHeight * 0.45),
    [Panel.Masks]: Math.round(gridHeight * 0.48),
    [Panel.Ai]: 300,
    [Panel.Metadata]: 300,
    [Panel.Export]: 340,
    [Panel.FolderTree]: 320,
    [Panel.Tethering]: 280,
    [Panel.Filmstrip]: 180,
  };

  const drawerMaxHeight = Math.max(drawerMinHeight, Math.round(gridHeight * 0.52));
  const drawerDefaultHeight = Math.min(
    drawerMaxHeight,
    Math.max(
      drawerMinHeight,
      (activePanel && PANEL_PREFERRED_HEIGHT[activePanel]) || Math.round(gridHeight * 0.4),
    ),
  );
  const drawerHeightValue = Math.max(
    drawerMinHeight,
    Math.min(drawerHeight ?? drawerDefaultHeight, drawerMaxHeight),
  );
  const isDrawerCollapsed = drawerHeightValue <= drawerMinHeight + 1;

  // Two fingers on the photo mean zoom, not editing: give the canvas the screen back.
  useEffect(() => {
    if (layoutMode !== 'compact') return;
    const pointers = new Set<number>();
    const handlePointerDown = (event: PointerEvent) => {
      pointers.add(event.pointerId);
      if (pointers.size >= 2) setDrawerHeight(drawerMinHeight);
    };
    const handlePointerUp = (event: PointerEvent) => pointers.delete(event.pointerId);
    window.addEventListener('pointerdown', handlePointerDown, { capture: true });
    window.addEventListener('pointerup', handlePointerUp);
    window.addEventListener('pointercancel', handlePointerUp);
    return () => {
      window.removeEventListener('pointerdown', handlePointerDown, { capture: true } as any);
      window.removeEventListener('pointerup', handlePointerUp);
      window.removeEventListener('pointercancel', handlePointerUp);
    };
  }, [layoutMode, drawerMinHeight]);

  useEffect(() => {
    if (layoutMode !== 'compact' || isDrawerCollapsed) return;
    setDrawerHeight(null);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activePanel, layoutMode]);

  const handleDrawerSnap = (height: number) => {
    if (height <= drawerMinHeight + 24) {
      setDrawerHeight(drawerMinHeight);
      return;
    }
    setDrawerHeight(Math.min(drawerMaxHeight, Math.max(drawerMinHeight, Math.round(height))));
  };

  const handleToggleDrawer = () => {
    setDrawerHeight(isDrawerCollapsed ? drawerDefaultHeight : drawerMinHeight);
  };

  const handleQuickPanelSelect = (panelId: Panel) => {
    handlePanelSelect(panelId);
    if (isDrawerCollapsed) setDrawerHeight(drawerDefaultHeight);
  };

  const drawerHeaderActions = (
    <div className="relative flex items-center gap-1">
      <button
        onPointerDown={(event) => event.stopPropagation()}
        onClick={(event) => {
          event.stopPropagation();
          setShowHistogram((prev) => !prev);
        }}
        aria-label="Histogram"
        className={clsx(
          'flex h-7 w-7 items-center justify-center rounded-md transition-colors',
          showHistogram ? 'bg-surface text-text-primary' : 'text-text-secondary active:bg-surface',
        )}
      >
        <BarChart3 size={14} />
      </button>
      <button
        ref={(node) => {
          actionsAnchorRef.current = node;
        }}
        onPointerDown={(event) => event.stopPropagation()}
        onClick={(event) => {
          event.stopPropagation();
          setShowActions((prev) => !prev);
        }}
        aria-label="Actions"
        className={clsx(
          'flex h-7 w-7 items-center justify-center rounded-md transition-colors',
          showActions ? 'bg-surface text-text-primary' : 'text-text-secondary active:bg-surface',
        )}
      >
        <MoreHorizontal size={14} />
      </button>
      {showActions && (
        <MobileActionsPopover anchor={actionsAnchorRef.current} onClose={() => setShowActions(false)}>
          <div className="w-[min(92vw,360px)]">{editorBottomBarComponent}</div>
        </MobileActionsPopover>
      )}
    </div>
  );

  const clipBarNode = hasClipBar ? (
    <div
      className={clsx(
        'shrink-0 overflow-hidden',
        !isResizing && !isInstantTransition && 'transition-all duration-300 ease-in-out',
      )}
      style={{ maxHeight: isFullScreen ? 0 : 56, opacity: isFullScreen ? 0 : 1 }}
    >
      <div className={layoutMode === 'compact' ? undefined : 'pt-2'}>
        <ClipBar compact={layoutMode === 'compact'} />
      </div>
    </div>
  ) : null;

  const editorMobilePanelNode =
    layoutMode === 'compact' ? (
      <MobileDrawer
        height={drawerHeightValue}
        maxHeight={drawerMaxHeight}
        isCollapsed={isDrawerCollapsed}
        isHidden={isFullScreen}
        activePanel={activePanel}
        onHeightChange={setDrawerHeight}
        onSnap={handleDrawerSnap}
        onToggleCollapsed={handleToggleDrawer}
        onMinHeightChange={setDrawerMinHeight}
        renderPanel={renderAppPanel}
        headerActions={drawerHeaderActions}
        switcher={
          <MobilePanelSwitcher activePanel={activePanel} onPanelSelect={handleQuickPanelSelect} />
        }
      />
    ) : null;

  return (
    <div
      ref={gridRef}
      className={clsx(
        'grow h-full min-h-0',
        besideViewer ? 'grid' : ['flex', layoutMode === 'compact' ? 'flex-col gap-2' : 'flex-col'],
      )}
      style={
        besideViewer
          ? {
              gridTemplateColumns: `${panelColumns} 0.5rem ${viewerColumn}`,
              gridTemplateRows: 'minmax(0, 1fr) auto',
              gridTemplateAreas: '"left split panels handle viewer" "timeline timeline timeline handle viewer"',
            }
          : undefined
      }
    >
      <div
        className={clsx(
          'relative flex-1 flex flex-col min-w-0',
          (layoutMode === 'compact' || besideViewer) && 'min-h-0',
        )}
        style={besideViewer ? { gridArea: 'viewer' } : undefined}
      >
        {editorNode}
        <AnimatePresence>
          {isFilmstripInSidePanel && isDraggingFilmstrip && <FilmstripDropzone height={bottomPanelHeight} />}
        </AnimatePresence>
      </div>
      {clipBarNode}
      {besideViewer && (
        <div ref={leftRef} className="flex min-w-0 min-h-0" style={{ gridArea: 'left' }}>
          {leftPanels}
        </div>
      )}
      {besideViewer && (
        <div
          className="cursor-col-resize"
          style={{ gridArea: 'split' }}
          onPointerDown={dragSplit}
          onDoubleClick={() => setUI({ portraitSplit: DEFAULT_PORTRAIT_SPLIT })}
        />
      )}
      {besideViewer && (
        <div ref={panelsRef} className="flex min-w-0 min-h-0" style={{ gridArea: 'panels' }}>
          {sidePanels}
        </div>
      )}
      {besideViewer && (
        <div
          className="cursor-col-resize"
          style={{ gridArea: 'handle' }}
          onPointerDown={dragViewer}
          onDoubleClick={() => setUI({ viewerWidth: null })}
        />
      )}
      {layoutMode === 'compact' ? editorMobilePanelNode : editorBottomBarNode}
    </div>
  );
}
