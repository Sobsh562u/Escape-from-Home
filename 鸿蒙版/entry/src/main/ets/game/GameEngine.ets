import { Mode, GameEvent, EVENTS, getEnding, Ending } from './GameData';

export type Tone = 'good' | 'bad' | 'day' | 'plain';

export interface LogLine {
  id: number;
  text: string;
  tone: Tone;
}

export class GameEngine {
  mode: Mode;
  hp: number;
  max: number;
  day: number = 0;
  money: number = 20;
  bread: number = 0;
  restToday: boolean = false;
  phoneToday: boolean = false;
  over: boolean = false;
  won: boolean = false;
  endingName: string = '';
  endingDesc: string = '';
  logs: LogLine[] = [];
  private seq: number = 0;

  constructor(mode: Mode) {
    this.mode = mode;
    this.hp = mode.hp;
    this.max = mode.hp;
    this.push(mode.label + '：' + mode.intro, 'day');
  }

  private push(text: string, tone: Tone): void {
    this.seq++;
    const line: LogLine = { id: this.seq, text: text, tone: tone };
    this.logs.push(line);
    if (this.logs.length > 60) {
      this.logs.shift();
    }
  }

  private clamp(): void {
    if (this.hp > this.max) {
      this.hp = this.max;
    }
    if (this.hp < 0) {
      this.hp = 0;
    }
  }

  /** 返回是否消耗了一天 */
  act(code: string): boolean {
    if (this.over) {
      return false;
    }
    if (code === 'exam') {
      this.exam();
    } else if (code === 'rest') {
      this.rest();
    } else if (code === 'work') {
      this.work();
    } else if (code === 'phone') {
      this.phone();
    } else if (code === 'run') {
      return this.runAway();
    } else if (code === 'police') {
      this.police();
      return true;
    } else {
      return false;
    }
    if (this.over) {
      return true;
    }
    this.day++;
    if (this.day > this.mode.goal) {
      this.finish(this.mode.key + '_win', '');
      return true;
    }
    this.dailyEvent();
    if (this.hp <= 0) {
      this.die();
    }
    return true;
  }

  shop(what: string): void {
    if (this.over) {
      return;
    }
    if (what === 'bread') {
      if (this.money < 15) {
        this.push('钱不够，面包买不起。', 'bad');
        return;
      }
      this.money -= 15;
      const before = this.hp;
      this.hp += 12;
      this.clamp();
      this.push('买了个面包蹲楼道里吃掉，+' + (this.hp - before) + ' 血。', 'good');
    } else if (what === 'med') {
      if (this.money < 40) {
        this.push('钱不够，药买不起。', 'bad');
        return;
      }
      this.money -= 40;
      const before = this.hp;
      this.hp += 25;
      this.clamp();
      this.push('买了盒退烧药硬吞下去，+' + (this.hp - before) + ' 血。', 'good');
    }
  }

  private exam(): void {
    const score = 25 + Math.floor(Math.random() * 76);
    if (score < 60) {
      const dmg = score < 30 ? 18 : 12;
      this.hp -= dmg;
      this.clamp();
      this.push('考了 ' + score + ' 分，卷子被拍在桌上，-' + dmg + ' 血。', 'bad');
    } else if (score >= 90) {
      const before = this.hp;
      this.hp += 12;
      this.clamp();
      this.push('考了 ' + score + ' 分，妈妈难得没说话，+' + (this.hp - before) + ' 血。', 'good');
    } else {
      const before = this.hp;
      this.hp += 6;
      this.clamp();
      this.push('考了 ' + score + ' 分，勉强过关，+' + (this.hp - before) + ' 血。', 'good');
    }
  }

  private rest(): void {
    if (this.restToday) {
      this.hp -= 3;
      this.clamp();
      this.push('白天再躺只会被踹门，-3 血。', 'bad');
      return;
    }
    this.restToday = true;
    const before = this.hp;
    this.hp += 10;
    this.clamp();
    this.push('你把自己埋进被子里睡到中午，+' + (this.hp - before) + ' 血。', 'good');
  }

  private work(): void {
    if (this.money >= 200) {
      this.push('钱攒够了，没必要再干这一趟。', 'day');
      return;
    }
    this.money += 40;
    this.hp -= 5;
    this.clamp();
    this.push('在楼下便利店搬了三小时货，老板塞给你 40 块，-5 血。', 'day');
  }

  private phone(): void {
    if (this.phoneToday) {
      this.push('手机没电了。', 'day');
      return;
    }
    this.phoneToday = true;
    const before = this.hp;
    this.hp += 6;
    this.clamp();
    this.push('蹲在厕所刷了半小时视频，+' + (this.hp - before) + ' 血。', 'good');
  }

  /** 返回 false 表示逃跑没跑成，这一天白过 */
  private runAway(): boolean {
    this.hp -= 20;
    this.clamp();
    this.push('刚把门拉开一条缝就被拽回来，抄起拖鞋打了一顿，-20 血，这一天白过。', 'bad');
    if (this.hp <= 0) {
      this.die();
    }
    return false;
  }

  private police(): void {
    this.push('你拨通了 110，把地址说清楚了。', 'day');
    this.finish(this.mode.key + '_call', 'orig_call');
  }

  private dailyEvent(): void {
    this.restToday = false;
    this.phoneToday = false;
    if (Math.random() > 0.55 || EVENTS.length === 0) {
      return;
    }
    const ev: GameEvent = EVENTS[Math.floor(Math.random() * EVENTS.length)];
    this.hp += ev.hp;
    this.clamp();
    const tail: string = ev.hp > 0 ? '+' + ev.hp + ' 血' : (ev.hp < 0 ? ev.hp + ' 血' : '什么也没变');
    this.push(ev.text + '（' + tail + '）', ev.hp >= 0 ? 'day' : 'bad');
  }

  private finish(key: string, fallback: string): void {
    let e: Ending = getEnding(key);
    if ((e.name === key) && fallback.length > 0) {
      e = getEnding(fallback);
    }
    this.over = true;
    this.won = true;
    this.endingName = e.name;
    this.endingDesc = e.desc;
  }

  private die(): void {
    this.over = true;
    this.won = false;
    this.endingName = '没撑到 18 岁';
    this.endingDesc = this.mode.label + ' · 第 ' + this.day + ' 天倒在床边';
  }
}
