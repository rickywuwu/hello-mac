/**
 * 悬浮格式条的选行判断与定位计算（纯函数，便于单元测试）
 * 规则：
 * - 单行选区：优先显示在选区上方
 * - 多行 / 自动换行选区：优先显示在选区下方
 * - 空间不足时翻转到另一侧
 */

/**
 * 根据选区矩形判断是否跨行（包含自动换行）
 * @param {Array<{ top: number, bottom: number, width: number, height: number }>} rects 选区客户端矩形列表
 * @returns {boolean}
 */
export function isMultiLineSelection(rects) {
  const list = Array.from(rects || []).filter((rect) => rect && rect.width > 1 && rect.height > 1);
  if (list.length <= 1) return false;

  const lineCenters = [];
  for (const rect of list) {
    const center = (rect.top + rect.bottom) / 2;
    const tolerance = Math.max(4, Math.min(rect.height, 24) * 0.4);
    if (!lineCenters.some((existing) => Math.abs(existing - center) < tolerance)) {
      lineCenters.push(center);
    }
    if (lineCenters.length > 1) return true;
  }
  return false;
}

/**
 * 计算悬浮格式条的垂直位置
 * @param {object} options 定位参数
 * @param {number} options.top 选区顶部（视口坐标）
 * @param {number} options.bottom 选区底部（视口坐标）
 * @param {number} options.toolbarHeight 格式条高度
 * @param {number} options.viewportHeight 视口高度
 * @param {boolean} [options.multiLine=false] 是否跨行或自动换行
 * @param {number} [options.padding=8] 与视口边缘的最小间距
 * @param {number} [options.gap=10] 与选区之间的间距
 * @returns {{ top: number, above: boolean, clamped: boolean }}
 */
export function computeToolbarPlacement({
  top,
  bottom,
  toolbarHeight,
  viewportHeight,
  multiLine = false,
  padding = 8,
  gap = 10,
}) {
  const aboveSpace = top - gap - padding;
  const belowSpace = viewportHeight - padding - (bottom + gap);
  const fitsAbove = aboveSpace >= toolbarHeight;
  const fitsBelow = belowSpace >= toolbarHeight;

  let above;
  if (!multiLine) {
    // 单行优先上方，上方不足时翻到下方
    above = fitsAbove || (!fitsBelow && aboveSpace >= belowSpace);
  } else {
    // 多行优先下方，下方不足时翻到上方
    above = !fitsBelow && (fitsAbove || aboveSpace > belowSpace);
  }

  const rawTop = above ? top - toolbarHeight - gap : bottom + gap;
  const maxTop = Math.max(padding, viewportHeight - toolbarHeight - padding);
  const clampedTop = Math.min(Math.max(rawTop, padding), maxTop);
  return {
    top: clampedTop,
    above,
    clamped: clampedTop !== rawTop,
  };
}
