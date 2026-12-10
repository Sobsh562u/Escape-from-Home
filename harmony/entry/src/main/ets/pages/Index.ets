// 逃家游戏 · 鸿蒙原生版（ArkTS / Stage 模型）
// 用法：把本文件内容整个覆盖到 entry/src/main/ets/pages/Index.ets
// 规则与网页版、C 版、C++ 版一致（六难度）；这一版不带存档导入导出。

@Entry
@Component
struct Index {
  private modeIds: string[] = ['orig', 'revert', 'hard', 'limit', 'run', 'endless']
  private modeNames: string[] = ['原始版', '反转版', '困难版', '极限版', '跑路版', '无尽版']
  private modeTarget: number[] = [5, 6570, 10, 5, 0, 0]
  private modeMax: number[] = [100, 100, 50, 100, 100, 100]
  private stationNames: string[] = ['幼儿园站', '学校站', '大学站', '终点站']

  @State modeIdx: number = 0
  @State day: number = 0
  @State hp: number = 100
  @State maxHp: number = 100
  @State money: number = 0
  @State stage: number = 0
  @State loop: number = 1
  @State over: boolean = false
  @State overText: string = ''
  @State asking: boolean = false
  @State askValue: string = ''
  @State lines: string[] = []

  aboutToAppear(): void {
    this.reset()
  }

  private rnd(n: number): number {
    return Math.floor(Math.random() * n)
  }

  private say(s: string): void {
    // 注意：@State 数组必须整体赋值才会触发刷新，push 改了内容但 UI 不会更新
    this.lines = this.lines.concat([s])
    if (this.lines.length > 300) {
      this.lines = this.lines.slice(this.lines.length - 300)
    }
  }

  private reset(): void {
    this.hp = this.modeMax[this.modeIdx]
    this.maxHp = this.modeMax[this.modeIdx]
    this.day = 0
    this.money = 0
    this.stage = -1
    this.loop = 1
    this.over = false
    this.overText = ''
    this.asking = false
    this.askValue = ''
    this.lines = []
    this.say('———— ' + this.modeNames[this.modeIdx] + ' ————')
    if (this.modeIdx === 4) {
      this.say('你被关在家里天天考试。攒够 60 块：50 买车票，10 买通弟弟。')
    } else if (this.modeIdx === 5) {
      this.say('同一辆车，一圈一圈地坐。过站会越来越危险。')
    } else if (this.modeIdx === 1) {
      this.say('这个版本里，考得好会掉血，考砸反而涨血。撑到第 6570 天去高考。')
    } else {
      this.say('你被关在家里天天考试，唯一的盼头是撑到 18 岁、名下有套房。')
    }
    this.say('血条 ' + this.hp + ' / ' + this.maxHp)
  }

  private hurt(n: number): void {
    this.hp = this.hp - n
    if (this.hp < 0) {
      this.hp = 0
    }
  }

  private heal(n: number): void {
    this.hp = this.hp + n
    if (this.hp > this.maxHp) {
      this.hp = this.maxHp
    }
  }

  private end(title: string, text: string): void {
    this.over = true
    this.overText = title
    this.say('==================')
    this.say(text)
    this.say('结局：' + title)
    this.say('==================')
  }

  private checkDead(): boolean {
    if (this.hp <= 0) {
      this.end('死了', '你倒在地上，再也没醒过来。')
      return true
    }
    return false
  }

  private exam(): void {
    if (this.over || this.stage >= 0) {
      return
    }
    const target = this.modeTarget[this.modeIdx]
    if (target > 0 && this.modeIdx !== 1 && this.day >= target) {
      this.end('逃出这个家', '第 ' + this.day + ' 天结束了，你还活着。18 岁生日，名下有房。')
      return
    }
    this.say('———— 第 ' + this.day + ' 天 ————')
    const score = this.rnd(101)
    this.say('你考了 ' + score + ' 分。')

    if (this.modeIdx === 0) {
      if (score === 0) {
        this.say('妈妈：你怎么能考 0 分？')
        this.hurt(40)
      } else if (score < 60) {
        this.say('妈妈：你怎么又考砸了？！')
        this.hurt(15)
      } else {
        this.say('妈妈：这次考得不错，奖励你！')
        this.heal(10)
      }
    } else if (this.modeIdx === 1) {
      const gains: number[] = [20, 40, 60, 80, 100]
      const pains: number[] = [20, 40, 60, 80, 10000]
      if (score < 60) {
        const g = gains[this.rnd(5)]
        this.say('妈妈居然笑了，还给你加了 ' + g + ' 点血。')
        this.heal(g)
      } else {
        const p = pains[this.rnd(5)]
        this.say('考得好，妈妈的脸更难看了。扣 ' + p + ' 血。')
        this.hurt(p)
      }
    } else if (this.modeIdx === 2) {
      if (score === 0) {
        this.say('妈妈：0 分？你要死啊！')
        this.hurt(25)
      } else if (score < 60) {
        this.say('妈妈：又不及格。')
        this.hurt(15)
      } else if (score < 90) {
        this.say('妈妈：还行吧。')
        this.heal(5)
      } else {
        this.say('妈妈：这次真不错。')
        this.heal(8)
      }
    } else if (this.modeIdx === 4 || this.modeIdx === 5) {
      if (score === 0) {
        this.say('妈妈：0 分就别吃饭了。')
        this.hurt(40)
      } else if (score < 60) {
        this.say('妈妈：又不及格。')
        this.hurt(15)
      } else {
        const gain = score >= 90 ? 3 + this.rnd(3) : 1 + this.rnd(3)
        this.money = this.money + gain
        this.say('妈妈塞给你 ' + gain + ' 块，让你别乱想。')
      }
    } else {
      if (score === 0) {
        this.say('妈妈解下皮带，抽在你的背上。')
        this.end('被皮带打死', '那一晚你没爬起来。')
        return
      }
      this.hurt(100 - score)
      this.say('扣 ' + (100 - score) + ' 血。')
    }

    this.day = this.day + 1
    this.say('血条 ' + this.hp + ' / ' + this.maxHp + (this.modeIdx >= 4 ? '，钱 ' + this.money + ' 块' : ''))
    if (this.checkDead()) {
      return
    }

    if (this.modeIdx === 1 && this.day >= this.modeTarget[1]) {
      this.gaokao()
      return
    }
    if (target > 0 && this.day >= target && this.modeIdx !== 1) {
      this.end('逃出这个家', '第 ' + this.day + ' 天结束了，你还活着。18 岁生日，名下有房。')
    }
  }

  private gaokao(): void {
    const score = this.rnd(751)
    this.say('高考！你考了 ' + score + ' 分！')
    if (score < 300) {
      this.end('考砸反而没人管，自由了', '妈妈气到晕倒，没人管你了。')
    } else if (score < 500) {
      this.end('普通录取', '你上了一所不好不坏的大学，离开了家。')
    } else if (score < 650) {
      this.end('重点大学', '通知书寄到家门口，妈妈第一次没骂你。')
    } else {
      this.end('状元', '整个小区都来道喜，门终于开了。')
    }
  }

  private runAway(): void {
    if (this.over) {
      return
    }
    this.say('你推开门，夜里风很凉。')
    if (this.modeIdx === 4 || this.modeIdx === 5) {
      if (this.money >= 60) {
        this.money = this.money - 60
        this.say('你把 50 块塞进售票窗口，又给了弟弟 10 块。弟弟把门开了一条缝。')
        this.stage = 0
        this.say('从这里开始：「等」公交不要钱，「打车」花 10 块直接过站。')
      } else if (this.money >= 50) {
        this.say('钱不够买通弟弟，只买到了车票，白跑一趟。')
        this.hurt(10)
      } else {
        this.say('你连车票钱都没有，被妈妈拽了回来。')
        this.hurt(20)
      }
      this.checkDead()
      return
    }
    if (this.modeIdx === 1) {
      if (this.day < 3650) {
        this.end('逃家成功', '你在天亮前跑出了城，没人追上来。')
      } else if (this.day < 6570) {
        this.say('你跑了半条街，又自己回来了。')
        this.hurt(20)
      } else {
        this.end('门口被抓', '你刚出楼道就被拽了回去。')
      }
      this.checkDead()
      return
    }
    if (this.modeIdx === 2) {
      if (this.rnd(100) < 20) {
        this.say('你被邻居看见了，扣 10 血。')
        this.hurt(10)
      } else {
        this.say('你跑出去两条街，还是回来了。扣 5 血。')
        this.hurt(5)
      }
    } else {
      this.say('你跑了，但门是锁着的。扣 5 血。')
      this.hurt(5)
    }
    this.checkDead()
  }

  private stationWait(): void {
    const cost = 20 + this.stage * 10 + (this.loop - 1) * 10
    let safe = 25 - this.stage * 5 - (this.loop - 1) * 5
    if (safe < 5) {
      safe = 5
    }
    if (this.rnd(100) < safe) {
      this.say('这一站没人认出你，你安全地走了过去。')
    } else {
      this.say('有人认出你了，你被拽住打了一顿。扣 ' + cost + ' 血。')
      this.hurt(cost)
      if (this.checkDead()) {
        return
      }
    }
    this.stage = this.stage + 1
    if (this.stage >= 3) {
      this.say('车报站：终点站到了。')
      this.say('终点站：「走了」下车出城，「坐」再坐一站会坐过站。')
    } else {
      this.say('过了这一站，下一站：' + this.stationNames[this.stage] + '。')
    }
  }

  private stationTaxi(): void {
    const fee = 10 + (this.modeIdx === 5 ? (this.loop - 1) * 5 : 0)
    if (this.money < fee) {
      this.say('钱不够，司机没停。')
      return
    }
    this.money = this.money - fee
    this.say('你打车直接过了这一站，花 ' + fee + ' 块。')
    this.stage = this.stage + 1
    if (this.stage >= 3) {
      this.say('车报站：终点站到了。')
    } else {
      this.say('下一站：' + this.stationNames[this.stage] + '。')
    }
  }

  private finalStation(goOut: boolean): void {
    if (this.over) {
      return
    }
    if (this.modeIdx === 5) {
      if (goOut) {
        this.end('终点站', '你在终点站下了车，天亮的时候已经不在这个城市了。')
      } else {
        this.endlessNext()
      }
      return
    }
    if (goOut) {
      this.end('终点站', '你在终点站下了车，出城的公路在眼前展开。')
    } else {
      this.end('坐过站', '车开过头了，你被原路送了回来。')
    }
  }

  private endlessNext(): void {
    this.loop = this.loop + 1
    this.stage = 0
    this.say('你又回到了幼儿园站，这是第 ' + this.loop + ' 圈。')
  }

  private callPolice(): void {
    if (this.over) {
      return
    }
    const endings: string[] = ['警察来了，做了笔录就走了', '警察说这是家务事，让你回家', '邻居帮你作证，妈妈被警告了一次', '你被送去了救助站，第二天又被领回', '电话打不通，你在楼道里坐到天亮']
    this.end('报警', endings[this.rnd(5)] + '。')
  }

  private authorMode(): void {
    this.asking = true
    this.askValue = ''
  }

  private applyAuthor(): void {
    const v = Number.parseInt(this.askValue)
    this.asking = false
    if (Number.isNaN(v)) {
      this.say('作者模式：这不是个数字。')
      return
    }
    if (this.modeIdx === 4) {
      this.money = v
      this.say('作者模式：你有 ' + v + ' 块。')
      return
    }
    if (this.modeIdx === 5) {
      this.say('作者模式：无尽版改钱请用「跑路版」，这里只改天数。')
    }
    if (v <= -100) {
      this.end('祖父悖论', '你把天数拨到 ' + v + '，时间线崩了，你从没出生过。')
      return
    }
    if (v < 0) {
      this.end('受精卵体外死亡', '你把天数拨到 ' + v + '，那时候你还不是一个细胞。')
      return
    }
    this.day = v
    this.say('作者模式：跳到第 ' + v + ' 天。')
  }

  build() {
    Column() {
      Row() {
        Text(this.modeNames[this.modeIdx])
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
        Blank()
        Text('第 ' + this.day + ' 天')
          .fontSize(14)
          .fontColor('#666666')
        Text('  血 ' + this.hp + '/' + this.maxHp)
          .fontSize(14)
          .fontColor('#666666')
        if (this.modeIdx >= 4) {
          Text('  钱 ' + this.money)
            .fontSize(14)
            .fontColor('#666666')
        }
      }
      .width('100%')
      .padding(12)

      Scroll() {
        Column() {
          ForEach(this.lines, (item: string, index: number) => {
            Text(item)
              .fontSize(15)
              .lineHeight(22)
              .width('100%')
              .margin({ bottom: 6 })
          }, (item: string, index: number) => index.toString())
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .width('100%')
      .padding({ left: 12, right: 12 })
      .scrollBar(BarState.Auto)

      if (this.asking) {
        Row() {
          TextInput({ placeholder: '输入数字（可负数）', text: this.askValue })
            .type(InputType.Normal)
            .layoutWeight(1)
            .onChange((v: string) => {
              this.askValue = v
            })
          Button('确定')
            .margin({ left: 8 })
            .onClick(() => {
              this.applyAuthor()
            })
          Button('取消')
            .margin({ left: 8 })
            .backgroundColor('#999999')
            .onClick(() => {
              this.asking = false
            })
        }
        .width('100%')
        .padding(12)
      }

      if (this.over) {
        Row() {
          Button('再来一局')
            .layoutWeight(1)
            .onClick(() => {
              this.reset()
            })
          Button('换难度')
            .layoutWeight(1)
            .margin({ left: 8 })
            .backgroundColor('#5a7d9a')
            .onClick(() => {
              this.modeIdx = (this.modeIdx + 1) % 6
              this.reset()
            })
        }
        .width('100%')
        .padding(12)
      } else if (this.stage >= 0) {
        if (this.stage >= 3) {
          Row() {
            Button('走了（下车出城）')
              .layoutWeight(1)
              .onClick(() => {
                this.finalStation(true)
              })
            Button('坐（再坐一站）')
              .layoutWeight(1)
              .margin({ left: 8 })
              .backgroundColor('#a05a5a')
              .onClick(() => {
                this.finalStation(false)
              })
          }
          .width('100%')
          .padding(12)
        } else {
          Row() {
            Button('等（不要钱）')
              .layoutWeight(1)
              .onClick(() => {
                this.stationWait()
              })
            Button('打车（10 块）')
              .layoutWeight(1)
              .margin({ left: 8 })
              .backgroundColor('#5a7d9a')
              .onClick(() => {
                this.stationTaxi()
              })
          }
          .width('100%')
          .padding(12)
        }
      } else {
        Row() {
          Button('考试')
            .layoutWeight(1)
            .onClick(() => {
              this.exam()
            })
          Button('跑')
            .layoutWeight(1)
            .margin({ left: 6 })
            .backgroundColor('#a05a5a')
            .onClick(() => {
              this.runAway()
            })
          Button('报警')
            .layoutWeight(1)
            .margin({ left: 6 })
            .backgroundColor('#7a7a7a')
            .onClick(() => {
              this.callPolice()
            })
          Button('作者')
            .layoutWeight(1)
            .margin({ left: 6 })
            .backgroundColor('#4a4a6a')
            .onClick(() => {
              this.authorMode()
            })
        }
        .width('100%')
        .padding(12)
      }
    }
    .width('100%')
    .height('100%')
  }
}
