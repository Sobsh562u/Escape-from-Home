import { MODES, Mode, totalEndings } from '../game/GameData';
import { GameEngine, LogLine, Tone } from '../game/GameEngine';

@Entry
@Component
struct Index {
  @State phase: string = 'menu';
  @State modeLabel: string = '';
  @State hp: number = 100;
  @State max: number = 100;
  @State day: number = 0;
  @State goal: number = 5;
  @State money: number = 0;
  @State logs: LogLine[] = [];
  @State over: boolean = false;
  @State endingName: string = '';
  @State endingDesc: string = '';
  @State showShop: boolean = false;
  private engine: GameEngine | null = null;

  private toneColor(tone: Tone): string {
    if (tone === 'good') {
      return '#6EE7A8';
    }
    if (tone === 'bad') {
      return '#FF7A85';
    }
    if (tone === 'day') {
      return '#FFD479';
    }
    return '#B8C2CC';
  }

  private hpColor(): string {
    if (this.hp <= this.max / 4) {
      return '#FF5C6C';
    }
    if (this.hp <= this.max / 2) {
      return '#FFC145';
    }
    return '#3DDC84';
  }

  private sync(): void {
    const g = this.engine;
    if (g === null) {
      return;
    }
    this.hp = g.hp;
    this.max = g.max;
    this.day = g.day;
    this.goal = g.mode.goal;
    this.money = g.money;
    this.logs = g.logs.slice(0);
    this.over = g.over;
    this.endingName = g.endingName;
    this.endingDesc = g.endingDesc;
  }

  private start(mode: Mode): void {
    this.engine = new GameEngine(mode);
    this.modeLabel = mode.label;
    this.showShop = false;
    this.phase = 'play';
    this.sync();
  }

  private play(code: string): void {
    const g = this.engine;
    if (g === null || g.over) {
      return;
    }
    if (code === 'shop') {
      this.showShop = true;
      return;
    }
    g.act(code);
    this.sync();
  }

  private buy(what: string): void {
    const g = this.engine;
    if (g === null || g.over) {
      return;
    }
    g.shop(what);
    this.sync();
  }

  private backToMenu(): void {
    this.engine = null;
    this.phase = 'menu';
    this.over = false;
    this.showShop = false;
    this.logs = [];
  }

  @Builder
  actionBtn(label: string, sub: string, code: string) {
    Column({ space: 2 }) {
      Text(label).fontSize(15).fontColor('#0B0F14').fontWeight(FontWeight.Medium)
      Text(sub).fontSize(10).fontColor('#33414D')
    }
    .layoutWeight(1)
    .height(52)
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#D9E2EA')
    .borderRadius(10)
    .onClick(() => {
      this.play(code);
    })
  }

  build() {
    Column() {
      // 顶部
      Row() {
        Text('逃家游戏').fontSize(18).fontColor('#FFFFFF').fontWeight(FontWeight.Bold)
        Text(' 鸿蒙版 v1.0.0').fontSize(11).fontColor('#6B7A88')
        Blank()
        if (this.phase === 'play') {
          Text('返回').fontSize(13).fontColor('#6EA8FF')
            .onClick(() => {
              this.backToMenu();
            })
        }
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 16, bottom: 12 })

      if (this.phase === 'menu') {
        this.menuView()
      } else {
        this.playView()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#0B0F14')
  }

  @Builder
  menuView() {
    Scroll() {
      Column({ space: 10 }) {
        Text('撑到 18 岁，名下有套房，就能逃出去。')
          .fontSize(13).fontColor('#8B98A5').margin({ bottom: 4 })
        Text('共 ' + totalEndings() + ' 个结局 · ' + MODES.length + ' 个难度')
          .fontSize(11).fontColor('#5C6B78').margin({ bottom: 8 })

        ForEach(MODES, (m: Mode, idx: number) => {
          Row({ space: 12 }) {
            Text((idx + 1).toString())
              .fontSize(12).fontColor('#4E5C69').width(22)
            Column({ space: 3 }) {
              Text(m.label).fontSize(15).fontColor('#EAF1F7')
              Text(m.intro.replace('【' + m.label + '】', ''))
                .fontSize(11).fontColor('#7C8A97')
                .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Text(m.goal + ' 天').fontSize(11).fontColor('#5C6B78')
          }
          .width('100%')
          .padding(12)
          .backgroundColor('#141B22')
          .borderRadius(12)
          .onClick(() => {
            this.start(m);
          })
        }, (m: Mode) => m.key)

        Text('提示：报警会直接进该难度的报警结局；逃跑没跑成的那天不算数。')
          .fontSize(11).fontColor('#4E5C69').margin({ top: 10, bottom: 30 })
      }
      .width('100%')
      .padding({ left: 16, right: 16 })
      .alignItems(HorizontalAlign.Start)
    }
    .layoutWeight(1)
    .scrollBar(BarState.Off)
  }

  @Builder
  playView() {
    Column({ space: 10 }) {
      // 状态条
      Column({ space: 8 }) {
        Row() {
          Text(this.modeLabel).fontSize(13).fontColor('#FFD479')
          Blank()
          Text('第 ' + this.day + ' / ' + this.goal + ' 天').fontSize(12).fontColor('#8B98A5')
        }
        .width('100%')
        Progress({ value: this.hp, total: this.max, type: ProgressType.Linear })
          .color(this.hpColor())
          .backgroundColor('#233039')
          .width('100%').height(8)
        Row() {
          Text('血 ' + this.hp).fontSize(12).fontColor(this.hpColor())
          Blank()
          Text('金币 ' + this.money).fontSize(12).fontColor('#C9D4DE')
        }
        .width('100%')
      }
      .width('100%')
      .padding(14)
      .backgroundColor('#141B22')
      .borderRadius(12)

      // 日志
      Scroll() {
        Column({ space: 8 }) {
          ForEach(this.logs, (item: LogLine) => {
            Text(item.text)
              .fontSize(13)
              .lineHeight(20)
              .fontColor(this.toneColor(item.tone))
              .width('100%')
          }, (item: LogLine) => item.id.toString())
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ bottom: 8 })
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
      .align(Alignment.Bottom)

      // 结局
      if (this.over) {
        Column({ space: 6 }) {
          Text('结局达成：' + this.endingName).fontSize(16).fontColor('#FFD479').fontWeight(FontWeight.Bold)
          if (this.endingDesc.length > 0) {
            Text(this.endingDesc).fontSize(12).fontColor('#8B98A5')
          }
          Text('再来一局').fontSize(14).fontColor('#0B0F14')
            .padding({ left: 18, right: 18, top: 8, bottom: 8 })
            .backgroundColor('#3DDC84')
            .borderRadius(18)
            .margin({ top: 8 })
            .onClick(() => {
              this.backToMenu();
            })
        }
        .width('100%')
        .padding(16)
        .backgroundColor('#1A222A')
        .borderRadius(12)
      } else {
        if (this.showShop) {
          Row({ space: 8 }) {
            Text('面包 15 元 +12 血').fontSize(12).fontColor('#0B0F14')
              .layoutWeight(1).textAlign(TextAlign.Center).height(38)
              .backgroundColor('#FFD479').borderRadius(9)
              .onClick(() => {
                this.buy('bread');
              })
            Text('药 40 元 +25 血').fontSize(12).fontColor('#0B0F14')
              .layoutWeight(1).textAlign(TextAlign.Center).height(38)
              .backgroundColor('#8FD3FF').borderRadius(9)
              .onClick(() => {
                this.buy('med');
              })
            Text('关').fontSize(12).fontColor('#C9D4DE')
              .width(38).height(38).textAlign(TextAlign.Center)
              .backgroundColor('#2A353E').borderRadius(9)
              .onClick(() => {
                this.showShop = false;
              })
          }
          .width('100%')
        } else {
          Column({ space: 8 }) {
            Row({ space: 8 }) {
              this.actionBtn('考试', '分数决定血', 'exam')
              this.actionBtn('睡觉', '一天一次', 'rest')
              this.actionBtn('打工', '+40 元', 'work')
            }
            .width('100%')
            Row({ space: 8 }) {
              this.actionBtn('刷手机', '回点血', 'phone')
              this.actionBtn('逃跑', '-20 血', 'run')
              this.actionBtn('小卖部', '买补给', 'shop')
            }
            .width('100%')
            Text('报警 110：直接进该难度的报警结局')
              .fontSize(11).fontColor('#6B7A88').width('100%').textAlign(TextAlign.Center)
              .padding({ top: 6, bottom: 6 })
              .onClick(() => {
                this.play('police');
              })
          }
          .width('100%')
        }
      }
    }
    .layoutWeight(1)
    .width('100%')
    .padding({ left: 14, right: 14, bottom: 14 })
  }
}
