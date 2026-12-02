/**
 * 通用侧边悬浮胶囊（方案 A 瘦身纯图标胶囊 + 方案 B 贴边半隐把手）。
 *
 * 交互逻辑与详情页智感握姿胶囊完全统一：
 * - 长按 280ms 后自由拖拽移动，拖拽时轻微放大（1.05x）；
 * - 松手按最近边自动吸附（左 / 右 / 底），位置与折叠态持久化；
 * - 展开态拖过屏幕边缘阈值（14vp）进入收起预览（0.86x + 0.72 透明度），松手贴边收起为 24×64vp 半隐把手；
 * - 收起态轻点把手平滑展开，长按拖拽可上下微调或换边并保持收起；
 * - 智感握姿变化时，左右停靠的展开态与收起态均自动换边（收起态不自动展开）；底部停靠保持不动。
 */

import { curves } from '@kit.ArkUI';
import { HAIRLINE_BORDER } from './UiEffects';

/** 停靠边：0 左，1 右，2 底 */
const DOCK_LEFT: number = 0;
const DOCK_RIGHT: number = 1;
const DOCK_BOTTOM: number = 2;

const EDGE_GAP: number = 12;
const COLLAPSE_OVERSHOOT: number = 36;
const COLLAPSE_THRESHOLD: number = 14;
const UNSAVED_OFFSET: number = -99999;

/** 展开态胶囊宽度（底停靠时为高度）：兼顾瘦身观感与拇指舒适触控 */
const EXPANDED_BREADTH: number = 52;
/** 收起态贴边半隐把手尺寸：窄边 24vp，长边 64vp */
const COLLAPSED_THICKNESS: number = 24;
const COLLAPSED_LENGTH: number = 64;

/** 胶囊里一格的数据 */
export interface SideBarItemData {
  /** 可选文案（纯图标格可不传或传空串） */
  label?: string;
  /** 可选副标题 */
  subLabel?: string;
  /** 可选系统图标 */
  icon?: Resource;
  /** 可选横向停靠（底边）时替换的图标，如 chevron_up -> chevron_left */
  horizontalIcon?: Resource;
  /** 可选单格图标颜色，覆盖全局 itemIconColor（如收藏红心、主题色阅读按钮） */
  iconColor?: ResourceColor;
  /** 可选单格透明度（如请求加载中 0.5） */
  opacity?: number;
  /** 可选状态标识，用于动态切换图标/颜色时触发精准刷新 */
  stateKey?: string;
  /** 不传视为可用 */
  enabled?: boolean;
  /** 是否以浅色圆底高亮为主操作（如「筛选」） */
  highlight?: boolean;
}

@Component
export struct SmartSideBar {
  /** 每一格的数据，排列方向由组件按停靠边决定 */
  @Prop items: SideBarItemData[] = [];
  /** 点击第 index 格 */
  onItemClick: (index: number) => void = () => {
  };
  /** 胶囊背景色 */
  capsuleColor: ResourceColor = $r('app.color.overlay_bg');
  /** 胶囊圆角 */
  capsuleRadius: number = 26;
  /** 胶囊描边 */
  capsuleBorder: BorderOptions = HAIRLINE_BORDER;
  /** 文字 / 图标 / 禁用态 / 高亮态颜色 */
  itemLabelColor: ResourceColor = $r('app.color.text_secondary');
  itemIconColor: ResourceColor = $r('app.color.text_primary');
  itemDisabledColor: ResourceColor = $r('app.color.text_disabled');
  highlightBgColor: ResourceColor = $r('app.color.brand_bg');
  highlightIconColor: ResourceColor = $r('app.color.brand');
  /** 首次进入时的停靠边：0 左、1 右、2 底 */
  defaultDock: number = DOCK_RIGHT;
  /** 左/右停靠时首次默认中心距底部安全区的高度（vp） */
  defaultOffsetFromBottom: number = 160;
  /** 是否允许停靠到底部（阅读页已有底部工具栏，可设为 false 仅允许左右停靠） */
  allowBottomDock: boolean = true;
  /** 位置持久化 key 前缀，多个胶囊需要各自不同 */
  storageKey: string = 'smartSideBar';

  /** 智感握姿落位（Index 全局策略层写入）：2=左手，0=右手/未握持 */
  @StorageProp('gripBtnPos') @Watch('onGripChanged') gripBtnPos: number = 0;
  @StorageProp('topSafeHeight') topSafeHeight: number = 0;
  @StorageProp('bottomSafeHeight') bottomSafeHeight: number = 0;

  /** 当前停靠边 */
  @State private dock: number = DOCK_RIGHT;
  /** 是否处于贴边半隐把手收起态 */
  @State private isCollapsed: boolean = false;
  /** 全屏承载层尺寸 */
  @State private containerW: number = 0;
  @State private containerH: number = 0;
  /** 展开态胶囊实测尺寸（用于精确定位与边界约束） */
  @State private expandedW: number = EXPANDED_BREADTH;
  @State private expandedH: number = 172;
  /** 沿停靠边方向记录的中心偏移：左/右停靠记 centerY，底停靠记 centerX */
  @State private dockOffset: number = UNSAVED_OFFSET;
  /** 位置是否已初始化 */
  @State private ready: boolean = false;

  /** 长按拖拽状态（与详情页握姿胶囊一致） */
  @State private isDragging: boolean = false;
  @State private willCollapseOnDrop: boolean = false;
  @State private dragX: number = 0;
  @State private dragY: number = 0;
  private dragStartX: number = 0;
  private dragStartY: number = 0;
  private dragStartDock: number = DOCK_RIGHT;
  private hasPanned: boolean = false;

  private savedDock: number = DOCK_RIGHT;
  private savedOffset: number = UNSAVED_OFFSET;
  private savedCollapsed: boolean = false;

  aboutToAppear(): void {
    PersistentStorage.persistProp(`${this.storageKey}Dock`, this.defaultDock);
    PersistentStorage.persistProp(`${this.storageKey}Offset`, UNSAVED_OFFSET);
    PersistentStorage.persistProp(`${this.storageKey}Collapsed`, false);
    this.savedDock = AppStorage.get<number>(`${this.storageKey}Dock`) ?? this.defaultDock;
    this.savedOffset = AppStorage.get<number>(`${this.storageKey}Offset`) ?? UNSAVED_OFFSET;
    this.savedCollapsed = AppStorage.get<boolean>(`${this.storageKey}Collapsed`) ?? false;
  }

  private getCurrentWidth(): number {
    if (this.isCollapsed) {
      return this.dock === DOCK_BOTTOM ? COLLAPSED_LENGTH : COLLAPSED_THICKNESS;
    }
    return this.expandedW;
  }

  private getCurrentHeight(): number {
    if (this.isCollapsed) {
      return this.dock === DOCK_BOTTOM ? COLLAPSED_THICKNESS : COLLAPSED_LENGTH;
    }
    return this.expandedH;
  }

  private clampY(rawY: number, height: number): number {
    let topLimit = this.topSafeHeight + 56;
    let bottomLimit = this.bottomSafeHeight + 24;
    let maxY = Math.max(topLimit, this.containerH - bottomLimit - height);
    return Math.max(topLimit, Math.min(maxY, rawY));
  }

  private clampX(rawX: number, width: number): number {
    let maxX = Math.max(EDGE_GAP, this.containerW - EDGE_GAP - width);
    return Math.max(EDGE_GAP, Math.min(maxX, rawX));
  }

  private getDockX(): number {
    let w = this.getCurrentWidth();
    if (this.dock === DOCK_LEFT) {
      return this.isCollapsed ? 0 : EDGE_GAP;
    }
    if (this.dock === DOCK_RIGHT) {
      return this.isCollapsed ? Math.max(0, this.containerW - w) : Math.max(0, this.containerW - w - EDGE_GAP);
    }
    // 底部停靠
    let centerX = this.dockOffset !== UNSAVED_OFFSET ? this.dockOffset : this.containerW / 2;
    return this.clampX(centerX - w / 2, w);
  }

  private getDockY(): number {
    let h = this.getCurrentHeight();
    if (this.dock === DOCK_BOTTOM) {
      if (this.isCollapsed) {
        return Math.max(0, this.containerH - h);
      }
      return Math.max(0, this.containerH - this.bottomSafeHeight - EDGE_GAP - h);
    }
    // 左 / 右停靠：默认落位在屏幕偏下、便于单手触及的位置
    let defaultCenterY = this.containerH - this.bottomSafeHeight - this.defaultOffsetFromBottom;
    let centerY = this.dockOffset !== UNSAVED_OFFSET ? this.dockOffset : defaultCenterY;
    return this.clampY(centerY - h / 2, h);
  }

  private getCurrentX(): number {
    return this.isDragging ? this.dragX : this.getDockX();
  }

  private getCurrentY(): number {
    return this.isDragging ? this.dragY : this.getDockY();
  }

  private initPosition(): void {
    if (this.ready || this.containerW <= 0 || this.containerH <= 0) {
      return;
    }
    let hasSaved = this.savedOffset !== UNSAVED_OFFSET;
    let initDock = hasSaved ? this.savedDock : this.defaultDock;
    if (!this.allowBottomDock && initDock === DOCK_BOTTOM) {
      initDock = this.defaultDock === DOCK_BOTTOM ? DOCK_RIGHT : this.defaultDock;
    }
    if (!hasSaved && this.defaultDock !== DOCK_BOTTOM) {
      initDock = this.gripBtnPos === 2 ? DOCK_LEFT : this.defaultDock;
    }
    this.dock = initDock;
    this.isCollapsed = this.savedCollapsed;
    if (hasSaved) {
      this.dockOffset = this.savedOffset;
    } else {
      this.dockOffset = initDock === DOCK_BOTTOM
        ? this.containerW / 2
        : this.containerH - this.bottomSafeHeight - this.defaultOffsetFromBottom;
    }
    this.ready = true;
    if (!hasSaved) {
      this.persist();
    }
  }

  private persist(): void {
    AppStorage.setOrCreate(`${this.storageKey}Dock`, this.dock);
    AppStorage.setOrCreate(`${this.storageKey}Offset`, this.dockOffset);
    AppStorage.setOrCreate(`${this.storageKey}Collapsed`, this.isCollapsed);
  }

  /** 智感握姿：左手停左，右手/未握持停右；展开态与收起态均自动换边，收起态不自动展开；底停靠保持不动 */
  private onGripChanged(): void {
    if (!this.ready || this.isDragging || this.dock === DOCK_BOTTOM) {
      return;
    }
    let target = this.gripBtnPos === 2 ? DOCK_LEFT : DOCK_RIGHT;
    if (target === this.dock) {
      return;
    }
    this.getUIContext().animateTo({ duration: 350, curve: curves.springMotion() }, () => {
      this.dock = target;
    });
    this.persist();
  }

  private beginDrag(): void {
    this.dragStartX = this.getDockX();
    this.dragStartY = this.getDockY();
    this.dragStartDock = this.dock;
    this.dragX = this.dragStartX;
    this.dragY = this.dragStartY;
    this.hasPanned = false;
    this.willCollapseOnDrop = false;
    this.getUIContext().animateTo({ duration: 150, curve: Curve.EaseOut }, () => {
      this.isDragging = true;
    });
  }

  private isPastCollapseEdge(dock: number, x: number, y: number, w: number, h: number): boolean {
    if (dock === DOCK_LEFT) {
      return x < -COLLAPSE_THRESHOLD;
    }
    if (dock === DOCK_RIGHT) {
      return x > this.containerW - w + COLLAPSE_THRESHOLD;
    }
    return y > this.containerH - h + COLLAPSE_THRESHOLD;
  }

  private updateDrag(offsetX: number, offsetY: number): void {
    let w = this.getCurrentWidth();
    let h = this.getCurrentHeight();
    let nextX = this.dragStartX + offsetX;
    let nextY = this.dragStartY + offsetY;
    this.dragX = Math.max(-COLLAPSE_OVERSHOOT, Math.min(this.containerW - w + COLLAPSE_OVERSHOOT, nextX));
    if (this.allowBottomDock) {
      let topLimit = this.topSafeHeight + 56;
      let maxDragY = this.containerH - h + COLLAPSE_OVERSHOOT;
      this.dragY = Math.max(topLimit, Math.min(maxDragY, nextY));
    } else {
      this.dragY = this.clampY(nextY, h);
    }
    // 两段式收起：仅往当前已停靠边外侧拖动越过阈值才进入收起预览；跨边拖动只旋转吸附不收起
    this.willCollapseOnDrop = !this.isCollapsed &&
      this.isPastCollapseEdge(this.dragStartDock, this.dragX, this.dragY, w, h);
  }

  private finishDrag(): void {
    if (!this.isDragging) {
      return;
    }
    if (!this.hasPanned) {
      this.getUIContext().animateTo({ duration: 180, curve: curves.springMotion() }, () => {
        this.isDragging = false;
        this.willCollapseOnDrop = false;
      });
      return;
    }
    let w = this.getCurrentWidth();
    let h = this.getCurrentHeight();
    let centerX = this.dragX + w / 2;
    let centerY = this.dragY + h / 2;

    let dLeft = centerX;
    let dRight = this.containerW - centerX;
    let dBottom = this.containerH - centerY;
    let targetDock = DOCK_RIGHT;
    let minDist = dRight;
    if (dLeft < minDist) {
      minDist = dLeft;
      targetDock = DOCK_LEFT;
    }
    if (this.allowBottomDock && dBottom < minDist) {
      targetDock = DOCK_BOTTOM;
    }

    // 第一次跨边拖拽仅完成旋转与吸附；已在目标边停靠时再向外拖越阈值才收起
    let shouldCollapse = this.isCollapsed ||
      (targetDock === this.dragStartDock &&
        this.isPastCollapseEdge(targetDock, this.dragX, this.dragY, w, h));

    let nextOffset = targetDock === DOCK_BOTTOM ? centerX : centerY;
    this.hasPanned = false;
    this.getUIContext().animateTo({ duration: 350, curve: curves.springMotion() }, () => {
      this.isDragging = false;
      this.willCollapseOnDrop = false;
      this.dock = targetDock;
      this.isCollapsed = shouldCollapse;
      this.dockOffset = nextOffset;
    });
    this.persist();
  }

  private expand(): void {
    if (this.isDragging) {
      return;
    }
    this.getUIContext().animateTo({ duration: 320, curve: curves.springMotion() }, () => {
      this.isCollapsed = false;
    });
    this.persist();
  }

  private getCollapsedBorderRadius(): BorderRadiuses {
    if (this.dock === DOCK_LEFT) {
      return { topLeft: 0, bottomLeft: 0, topRight: 14, bottomRight: 14 };
    }
    if (this.dock === DOCK_BOTTOM) {
      return { topLeft: 14, topRight: 14, bottomLeft: 0, bottomRight: 0 };
    }
    return { topLeft: 14, bottomLeft: 14, topRight: 0, bottomRight: 0 };
  }

  private getCollapsedBorder(): BorderOptions {
    if (this.dock === DOCK_LEFT) {
      return { width: { left: 0, top: 0.5, right: 0.5, bottom: 0.5 }, color: $r('sys.color.comp_divider') };
    }
    if (this.dock === DOCK_BOTTOM) {
      return { width: { left: 0.5, top: 0.5, right: 0.5, bottom: 0 }, color: $r('sys.color.comp_divider') };
    }
    return { width: { left: 0.5, top: 0.5, right: 0, bottom: 0.5 }, color: $r('sys.color.comp_divider') };
  }

  private getCollapsedResponseRegion(): Rectangle {
    if (this.dock === DOCK_LEFT) {
      return { x: 0, y: -4, width: 40, height: COLLAPSED_LENGTH + 8 };
    }
    if (this.dock === DOCK_BOTTOM) {
      return { x: -4, y: -16, width: COLLAPSED_LENGTH + 8, height: 40 };
    }
    return { x: -16, y: -4, width: 40, height: COLLAPSED_LENGTH + 8 };
  }

  private itemEnabled(item: SideBarItemData): boolean {
    return item.enabled !== false;
  }

  @Builder
  collapsedHandle() {
    Stack() {
      // 方案 B · 贴边半隐把手内嵌主题色指示条
      Column()
        .width(this.dock === DOCK_BOTTOM ? 24 : 3.5)
        .height(this.dock === DOCK_BOTTOM ? 3.5 : 24)
        .borderRadius(2)
        .backgroundColor(this.highlightIconColor)
    }
    .width(this.dock === DOCK_BOTTOM ? COLLAPSED_LENGTH : COLLAPSED_THICKNESS)
    .height(this.dock === DOCK_BOTTOM ? COLLAPSED_THICKNESS : COLLAPSED_LENGTH)
    .borderRadius(this.getCollapsedBorderRadius())
    .backgroundBlurStyle(BlurStyle.Thin)
    .backgroundColor(this.capsuleColor)
    .linearGradient({
      angle: 180,
      colors: [['#1FFFFFFF', 0], ['#00FFFFFF', 0.4]]
    })
    .border(this.getCollapsedBorder())
    .shadow({
      radius: 10,
      color: $r('app.color.scrim'),
      offsetX: 0,
      offsetY: 2
    })
    .responseRegion(this.getCollapsedResponseRegion())
    .onClick(() => this.expand())
  }

  @Builder
  capsuleItems() {
    ForEach(this.items, (item: SideBarItemData, index: number) => {
      SideBarItem({
        label: item.label !== undefined ? item.label : '',
        subLabel: item.subLabel !== undefined ? item.subLabel : '',
        icon: item.icon !== undefined ? item.icon : null,
        horizontalIcon: item.horizontalIcon !== undefined ? item.horizontalIcon : null,
        customIconColor: item.iconColor !== undefined ? item.iconColor : null,
        itemOpacity: item.opacity !== undefined ? item.opacity : 1,
        isEnabled: this.itemEnabled(item),
        isHighlight: item.highlight === true,
        isHorizontal: this.dock === DOCK_BOTTOM,
        labelColor: this.itemLabelColor,
        iconColor: this.itemIconColor,
        disabledColor: this.itemDisabledColor,
        highlightBgColor: this.highlightBgColor,
        highlightIconColor: this.highlightIconColor,
        onItemClick: () => {
          this.onItemClick(index);
        }
      })
    }, (item: SideBarItemData, index: number) =>
      `${index}_${item.label ?? ''}_${item.subLabel ?? ''}_${item.enabled ?? true}_${item.highlight ?? false}_${item.stateKey ?? ''}_${item.opacity ?? 1}`)
  }

  @Builder
  expandedCapsule() {
    if (this.dock === DOCK_BOTTOM) {
      Row({ space: 4 }) {
        this.capsuleItems()
      }
      .height(EXPANDED_BREADTH)
      .alignItems(VerticalAlign.Center)
      .padding({ left: 6, right: 6 })
      .borderRadius(this.capsuleRadius)
      .backgroundBlurStyle(BlurStyle.Thin)
      .backgroundColor(this.capsuleColor)
      .linearGradient({
        angle: 180,
        colors: [['#1FFFFFFF', 0], ['#00FFFFFF', 0.4]]
      })
      .border(this.capsuleBorder)
      .shadow({
        radius: 12,
        color: $r('app.color.scrim'),
        offsetX: 0,
        offsetY: 3
      })
      // 吸收胶囊缝隙点击防止穿透到下层列表；禁止用 HitTestMode.Block（会拦截子节点点击）
      .onClick(() => {
      })
      .onAreaChange((_oldArea: Area, newArea: Area) => {
        let w = Number(newArea.width);
        let h = Number(newArea.height);
        if (w > 0 && h > 0) {
          this.expandedW = w;
          this.expandedH = h;
        }
      })
    } else {
      Column({ space: 4 }) {
        this.capsuleItems()
      }
      .width(EXPANDED_BREADTH)
      .alignItems(HorizontalAlign.Center)
      .padding({ top: 6, bottom: 6 })
      .borderRadius(this.capsuleRadius)
      .backgroundBlurStyle(BlurStyle.Thin)
      .backgroundColor(this.capsuleColor)
      .linearGradient({
        angle: 180,
        colors: [['#1FFFFFFF', 0], ['#00FFFFFF', 0.4]]
      })
      .border(this.capsuleBorder)
      .shadow({
        radius: 12,
        color: $r('app.color.scrim'),
        offsetX: 0,
        offsetY: 3
      })
      // 吸收胶囊缝隙点击防止穿透到下层列表；禁止用 HitTestMode.Block（会拦截子节点点击）
      .onClick(() => {
      })
      .onAreaChange((_oldArea: Area, newArea: Area) => {
        let w = Number(newArea.width);
        let h = Number(newArea.height);
        if (w > 0 && h > 0) {
          this.expandedW = w;
          this.expandedH = h;
        }
      })
    }
  }

  build() {
    Stack() {
      if (this.containerW > 0 && this.containerH > 0) {
        Column() {
          if (this.isCollapsed) {
            this.collapsedHandle()
          } else {
            this.expandedCapsule()
          }
        }
        .position({
          x: this.getCurrentX(),
          y: this.getCurrentY()
        })
        .scale(this.willCollapseOnDrop
          ? { x: 0.86, y: 0.86 }
          : (this.isDragging ? { x: 1.05, y: 1.05 } : { x: 1, y: 1 }))
        .opacity(this.ready ? (this.willCollapseOnDrop ? 0.72 : 1) : 0)
        .priorityGesture(
          GestureGroup(
            GestureMode.Sequence,
            LongPressGesture({ repeat: false, duration: 280 })
              .onAction(() => {
                this.beginDrag();
              })
              .onActionEnd(() => {
                if (!this.hasPanned) {
                  this.finishDrag();
                }
              }),
            PanGesture({ distance: 1 })
              .onActionStart(() => {
                this.hasPanned = true;
              })
              .onActionUpdate((event: GestureEvent) => {
                this.updateDrag(event.offsetX, event.offsetY);
              })
              .onActionEnd(() => {
                this.finishDrag();
              })
              .onActionCancel(() => {
                this.finishDrag();
              })
          ).onCancel(() => {
            this.finishDrag();
          })
        )
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      let w = Number(newArea.width);
      let h = Number(newArea.height);
      if (w > 0 && h > 0) {
        this.containerW = w;
        this.containerH = h;
        if (!this.ready) {
          this.initPosition();
        }
      }
    })
  }
}

/**
 * 瘦身侧边胶囊里的一格：支持纯图标、高亮圆形主操作、紧凑文字（如 2/5 页码）。
 */
@Component
export struct SideBarItem {
  @Prop label: string = '';
  @Prop subLabel: string = '';
  icon: Resource | null = null;
  horizontalIcon: Resource | null = null;
  customIconColor: ResourceColor | null = null;
  @Prop itemOpacity: number = 1;
  @Prop isEnabled: boolean = true;
  @Prop isHighlight: boolean = false;
  @Prop isHorizontal: boolean = false;
  labelColor: ResourceColor = $r('app.color.text_secondary');
  iconColor: ResourceColor = $r('app.color.text_primary');
  disabledColor: ResourceColor = $r('app.color.text_disabled');
  highlightBgColor: ResourceColor = $r('app.color.brand_bg');
  highlightIconColor: ResourceColor = $r('app.color.brand');
  onItemClick: () => void = () => {
  };

  private resolveIcon(): Resource | null {
    if (this.isHorizontal && this.horizontalIcon !== null) {
      return this.horizontalIcon;
    }
    return this.icon;
  }

  private resolveIconColor(fallback: ResourceColor): ResourceColor {
    if (!this.isEnabled) {
      return this.disabledColor;
    }
    return this.customIconColor !== null ? this.customIconColor : fallback;
  }

  build() {
    if (this.isHighlight && this.resolveIcon() !== null) {
      // 主操作：浅色圆底 + 主题色图标
      Stack() {
        SymbolGlyph(this.resolveIcon()!)
          .fontSize(20)
          .fontWeight(FontWeight.Medium)
          .fontColor([this.resolveIconColor(this.highlightIconColor)])
      }
      .width(40)
      .height(40)
      .borderRadius(20)
      .backgroundColor(this.highlightBgColor)
      .opacity(this.itemOpacity)
      .onClick(() => {
        if (this.isEnabled) {
          this.onItemClick();
        }
      })
    } else if (this.resolveIcon() !== null && this.label.length === 0) {
      // 纯图标格（如上一页 / 下一页箭头、收藏 / 下载 / 阅读）
      Stack() {
        SymbolGlyph(this.resolveIcon()!)
          .fontSize(20)
          .fontWeight(FontWeight.Medium)
          .fontColor([this.resolveIconColor(this.iconColor)])
      }
      .width(this.isHorizontal ? 38 : 44)
      .height(this.isHorizontal ? 44 : 38)
      .borderRadius(18)
      .opacity(this.itemOpacity)
      .onClick(() => {
        if (this.isEnabled) {
          this.onItemClick();
        }
      })
    } else {
      // 紧凑文字格（如 2/5 页码）或图标+文字格
      Column({ space: 2 }) {
        if (this.resolveIcon() !== null) {
          SymbolGlyph(this.resolveIcon()!)
            .fontSize(20)
            .fontColor([this.resolveIconColor(this.iconColor)])
        }
        if (this.label.length > 0) {
          Text(this.label)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .minFontSize(9)
            .maxFontSize(12)
            .maxLines(1)
            .textAlign(TextAlign.Center)
            .fontFeature('"tnum" 1')
            .fontColor(this.isEnabled ? this.labelColor : this.disabledColor)
        }
        if (this.subLabel.length > 0) {
          Text(this.subLabel)
            .fontSize(9)
            .minFontSize(7)
            .maxFontSize(9)
            .maxLines(1)
            .textAlign(TextAlign.Center)
            .fontFeature('"tnum" 1')
            .fontColor(this.isEnabled ? this.labelColor : this.disabledColor)
        }
      }
      .width(this.isHorizontal ? undefined : 46)
      .height(this.isHorizontal ? 44 : (this.subLabel.length > 0 ? 36 : 32))
      .padding(this.isHorizontal ? { left: 8, right: 8 } : { left: 2, right: 2 })
      .justifyContent(FlexAlign.Center)
      .onClick(() => {
        if (this.isEnabled) {
          this.onItemClick();
        }
      })
    }
  }
}
