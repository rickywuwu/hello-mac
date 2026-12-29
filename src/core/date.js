/**
 * 日期工具：全部基于本地时区计算，避免 UTC 偏移导致日期错位
 */

const WEEKDAY_FULL = ['星期日', '星期一', '星期二', '星期三', '星期四', '星期五', '星期六'];
const WEEKDAY_SHORT = ['日', '一', '二', '三', '四', '五', '六'];
const DAY_MS = 24 * 60 * 60 * 1000;

/** 补零为两位数 */
export function pad2(number) {
  return String(number).padStart(2, '0');
}

/**
 * 将 Date 转为本地日期键 YYYY-MM-DD
 * @param {Date|string|number} [input] 日期对象或可解析日期
 * @returns {string}
 */
export function toDateKey(input = new Date()) {
  const date = input instanceof Date ? input : new Date(input);
  if (Number.isNaN(date.getTime())) return '';
  return `${date.getFullYear()}-${pad2(date.getMonth() + 1)}-${pad2(date.getDate())}`;
}

/**
 * 解析日期键为本地零点 Date，非法输入返回 null
 * @param {string} key YYYY-MM-DD
 * @returns {Date|null}
 */
export function parseDateKey(key) {
  if (typeof key !== 'string') return null;
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(key);
  if (!match) return null;
  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
  const date = new Date(year, month - 1, day);
  if (date.getFullYear() !== year || date.getMonth() !== month - 1 || date.getDate() !== day) {
    return null;
  }
  return date;
}

/** 返回今天的日期键 */
export function todayKey() {
  return toDateKey(new Date());
}

/**
 * 日期键加减天数
 * @param {string} key 日期键
 * @param {number} delta 天数差
 * @returns {string}
 */
export function addDays(key, delta) {
  const date = parseDateKey(key) || new Date();
  date.setDate(date.getDate() + delta);
  return toDateKey(date);
}

/**
 * 月份平移
 * @param {number} year 年
 * @param {number} month 月（1-12）
 * @param {number} delta 平移月数
 * @returns {{ year: number, month: number }}
 */
export function shiftMonth(year, month, delta) {
  const date = new Date(year, month - 1 + delta, 1);
  return { year: date.getFullYear(), month: date.getMonth() + 1 };
}

/**
 * 格式化中文完整日期：2026年12月28日 星期一
 * @param {string|Date} input 日期键或 Date
 * @returns {string}
 */
export function formatChineseDate(input) {
  const date = typeof input === 'string' ? parseDateKey(input) : input;
  if (!date || Number.isNaN(date.getTime())) return '';
  return `${date.getFullYear()}年${date.getMonth() + 1}月${date.getDate()}日 ${WEEKDAY_FULL[date.getDay()]}`;
}

/**
 * 格式化中文短日期：12月28日 周一
 * @param {string|Date} input 日期键或 Date
 * @param {boolean} [withWeekday=true] 是否带星期
 * @returns {string}
 */
export function formatShortDate(input, withWeekday = true) {
  const date = typeof input === 'string' ? parseDateKey(input) : input;
  if (!date || Number.isNaN(date.getTime())) return '';
  const base = `${date.getMonth() + 1}月${date.getDate()}日`;
  return withWeekday ? `${base} 周${WEEKDAY_SHORT[date.getDay()]}` : base;
}

/**
 * 月份标题：2026年12月
 * @param {number} year 年
 * @param {number} month 月
 * @returns {string}
 */
export function formatMonthTitle(year, month) {
  return `${year}年${month}月`;
}

/**
 * 生成月历网格（周一为一周起点，共 42 格）
 * @param {number} year 年
 * @param {number} month 月（1-12）
 * @returns {Array<{ dateKey: string, day: number, inMonth: boolean }>}
 */
export function getMonthCells(year, month) {
  const first = new Date(year, month - 1, 1);
  const offset = (first.getDay() + 6) % 7;
  const start = new Date(year, month - 1, 1 - offset);
  const cells = [];
  for (let index = 0; index < 42; index += 1) {
    const date = new Date(start.getFullYear(), start.getMonth(), start.getDate() + index);
    cells.push({
      dateKey: toDateKey(date),
      day: date.getDate(),
      inMonth: date.getFullYear() === year && date.getMonth() === month - 1,
    });
  }
  return cells;
}

/**
 * 格式化 ISO 时间为 HH:mm
 * @param {string} iso 时间字符串
 * @returns {string}
 */
export function formatTime(iso) {
  if (!iso) return '';
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return '';
  return `${pad2(date.getHours())}:${pad2(date.getMinutes())}`;
}

/**
 * 相对时间：刚刚 / N 分钟前 / N 小时前 / 昨天 / N 天前 / 日期
 * @param {string} iso ISO 时间
 * @param {Date} [now] 当前时间，便于测试注入
 * @returns {string}
 */
export function relativeTime(iso, now = new Date()) {
  if (!iso) return '';
  const then = new Date(iso);
  if (Number.isNaN(then.getTime())) return '';
  const diff = now.getTime() - then.getTime();
  if (diff < 60 * 1000) return '刚刚';
  const minutes = Math.floor(diff / 60000);
  if (minutes < 60) return `${minutes} 分钟前`;
  const hours = Math.floor(diff / 3600000);
  if (hours < 24) return `${hours} 小时前`;
  const days = Math.floor(diff / DAY_MS);
  if (days === 1) return '昨天';
  if (days < 7) return `${days} 天前`;
  if (then.getFullYear() === now.getFullYear()) {
    return `${then.getMonth() + 1}月${then.getDate()}日`;
  }
  return `${then.getFullYear()}年${then.getMonth() + 1}月${then.getDate()}日`;
}

/**
 * 计算截止日期状态
 * @param {string} dueDate 截止日期键
 * @param {string} [today] 今天日期键
 * @param {string} [dueTime] 截止时间 HH:mm（可选）
 * @param {Date} [now] 当前时间，便于测试注入
 * @returns {{ state: 'none'|'overdue'|'today'|'tomorrow'|'upcoming', text: string, overdueDays?: number }}
 */
export function getDueInfo(dueDate, today = todayKey(), dueTime = '', now = new Date()) {
  if (!dueDate) return { state: 'none', text: '' };
  const due = parseDateKey(dueDate);
  const todayDate = parseDateKey(today);
  if (!due || !todayDate) return { state: 'none', text: '' };
  const timeMatch = /^([01]\d|2[0-3]):([0-5]\d)$/.exec(String(dueTime || ''));
  if (timeMatch) {
    const target = new Date(due.getFullYear(), due.getMonth(), due.getDate(), Number(timeMatch[1]), Number(timeMatch[2]), 0, 0);
    const timeLabel = `${timeMatch[1]}:${timeMatch[2]}`;
    const diffMs = now.getTime() - target.getTime();
    if (diffMs > 0 && dueDate >= today) {
      // 当天带具体时间的待办已过期时，优先显示分钟/小时级逾期
      const minutes = Math.max(1, Math.floor(diffMs / 60000));
      if (minutes < 60) return { state: 'overdue', text: `已逾期 ${minutes} 分钟`, overdueDays: 0 };
      const hours = Math.floor(minutes / 60);
      if (hours < 24) return { state: 'overdue', text: `已逾期 ${hours} 小时`, overdueDays: 0 };
    }
    if (dueDate === today && diffMs <= 0) return { state: 'today', text: `今天 ${timeLabel} 到期` };
    if (dueDate === addDays(today, 1) && diffMs <= 0) return { state: 'tomorrow', text: `明天 ${timeLabel} 到期` };
    if (dueDate > today && diffMs <= 0) {
      const sameYear = due.getFullYear() === todayDate.getFullYear();
      return {
        state: 'upcoming',
        text: sameYear
          ? `${due.getMonth() + 1}月${due.getDate()}日 ${timeLabel} 到期`
          : `${due.getFullYear()}年${due.getMonth() + 1}月${due.getDate()}日 ${timeLabel} 到期`,
      };
    }
  }
  if (dueDate < today) {
    const overdueDays = Math.max(1, Math.round((todayDate.getTime() - due.getTime()) / DAY_MS));
    return {
      state: 'overdue',
      text: overdueDays === 1 ? '昨天到期' : `已逾期 ${overdueDays} 天`,
      overdueDays,
    };
  }
  if (dueDate === today) return { state: 'today', text: '今天到期' };
  if (dueDate === addDays(today, 1)) return { state: 'tomorrow', text: '明天到期' };
  const sameYear = due.getFullYear() === todayDate.getFullYear();
  const text = sameYear
    ? `${due.getMonth() + 1}月${due.getDate()}日到期`
    : `${due.getFullYear()}年${due.getMonth() + 1}月${due.getDate()}日到期`;
  return { state: 'upcoming', text };
}
