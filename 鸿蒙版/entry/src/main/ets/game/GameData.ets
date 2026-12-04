export interface Mode {
  key: string;
  label: string;
  hp: number;
  goal: number;
  intro: string;
  note: string;
}

export interface Ending {
  key: string;
  name: string;
  desc: string;
}

export interface GameEvent {
  hp: number;
  text: string;
}

export const MODES: Mode[] = [
  { key: "orig", label: "原始版", hp: 100, goal: 5, intro: "【原始版】撑过 5 天，就能在 18 岁那天走出这个家门。", note: "原始版：撑过 5 天即通关。考 0 分扣 40 血，60 分以下扣 15 血，60 分以上加 10 血。逃跑会被抓回来打一顿，扣 20 血。" },
  { key: "revert", label: "反转版", hp: 100, goal: 6570, intro: "【反转版】这里的规则全是反的，先别急着高兴。", note: "反转版：规则全反，考砸加血、考好扣血；要撑到 6570 天（18 岁）才高考，分数越高结局越惨。" },
  { key: "hard", label: "困难版", hp: 50, goal: 10, intro: "【困难版】只有 50 点血，要熬 10 天。", note: "困难版：血条只有 50，要撑 10 天。考 0 分扣 25 血，跑也有代价，报警没人来救。" },
  { key: "limit", label: "极限版", hp: 100, goal: 5, intro: "【极限版】扣血等于 100 减去分数，考砸一次可能就没了。", note: "极限版：扣血 = 100 - 分数，分数越低掉得越狠；考 0 分爸爸直接解皮带打死，血再多也没用。撑过 5 天通关。" },
  { key: "run", label: "跑路版", hp: 100, goal: 10, intro: "【跑路版】每天考试攒钱，够 60 块就能出门坐车。", note: "跑路版：60 分以上才有钱（60–89 分 1–3 块，90 分以上 3–5 块），60 分以下不给钱还扣血。车票 50 + 买通弟弟 10 = 60 块才能出门。出门后过三站：幼儿园、学校、大学，等车会被袭击，打车 10 块安全通过。钱够了也可以一直待在家里，不走。" },
  { key: "school", label: "校园版", hp: 100, goal: 10, intro: "【校园版】一天一节课，撑过 10 节就毕业。", note: "校园版：点「考试」= 上一节课（一天）。点名答对加血，答错罚站扣血；点「逃跑」= 逃课，被教导主任在天台逮住扣 20 血。上课玩手机超过 60 秒，班长会记你名字，手机被收走。" },
  { key: "phone", label: "手机版", hp: 80, goal: 6, intro: "【手机版】手机就是命，玩得越久，家里越炸。", note: "手机版：血条只有 80，撑 6 天。每局用机超过 90 秒，妈妈就会翻你的手机：考试时额外扣血、手机没收。考 60 分以下照旧扣 20 血。" },
  { key: "storm", label: "停电版", hp: 100, goal: 7, intro: "【停电版】外面暴雨，屋里停电，撑过 7 个雨夜。", note: "停电版：撑 7 天。每天有 6 成概率停电：黑灯瞎火写卷子，分数最高只算 50 分，还要扣 10 血。另有 1 成概率一楼进水，泡在水里扣 20 血。逃跑是蹚水出小区，水到腰，扣 25 血。110 打不通——暴雨天线路全占线。" },
  { key: "summer", label: "暑假版", hp: 100, goal: 15, intro: "【暑假版】没有考试，只有 15 天暑假。撑到开学就是通关。", note: "暑假版：点「考试」= 过完一天暑假，每天随机：在家写作业（不扣血）、公园玩（+5 血）、被逼去补习班（-12 血）、帮邻居搬东西（+8 血）、同学约游泳（+10 血）。逃跑=溜出去玩被抓，扣 15 血。110 打过去，警察说暑假警情多，让你自己回家。" },
  { key: "newyear", label: "过年版", hp: 100, goal: 7, intro: "【过年版】过年七天，一屋子亲戚盯着你。撑到初七就算过关。", note: "过年版：撑 7 天。考砸了有 45% 概率被亲戚拦下——“小孩嘛，别为难他”，这一下不扣血；没人拦就照常扣 18 血。逃跑是从亲戚堆里挤出去，被三个人拦回来扣 18 血。110 大过年的，警察让你自己调解。手机里的浏览器打开 192.168.1.1，能看见家里连了多少人。" },
  { key: "winter", label: "寒假版", hp: 80, goal: 12, intro: "【寒假版】没有暖气，窗外下着雪，要在家里撑过 12 天。", note: "寒假版：血条 80，撑 12 天开学。每天检查作业，写好了加 6 血，没写完扣 12 血。半夜翻窗想跑，零下八度冻回来扣 14 血。110 大冷天的，警察让你赶紧回家。" },
  { key: "checkup", label: "体检版", hp: 70, goal: 3, intro: "【体检版】学校组织体检，医生会看你的胳膊。撑过 3 天，档案上别留下东西。", note: "体检版：血条 70，撑 3 天。每天体检：指标全正常加 6 血；医生看到淤青扣 10 血；被单独留下记录扣 20 血。想溜被班主任拎回来扣 15 血。110 打过去，接线员说能转妇联，手机被妈妈夺走。" },
  { key: "parentmeet", label: "家长会版", hp: 75, goal: 4, intro: "【家长会版】班主任要开家长会，妈妈会坐在教室后排。撑过 4 天，别让她听见什么。", note: "家长会版：血条 75，撑 4 天。每天老师点名说情况：表现稳加 5 血；被点名批评扣 13 血；说漏嘴要家访扣 18 血。想装病躲过去，被班主任堵在办公室扣 16 血。110 打过去，接线员说先跟老师谈，电话被挂。" },
  { key: "endless", label: "无尽版", hp: 100, goal: 5, intro: "【无尽版】考够 60 分才有钱出门，出门后四站一圈接一圈，没有尽头。", note: "无尽版：幼儿园 → 学校 → 大学 → 终点站，一圈接一圈，没有通关。每进一圈，打车费 +5 块、被逮住多扣 10 血、平安率 −5%（最低 5%）。终点站是补给站：扣 15 血、平安 40%，过了它就进下一圈。血条归零就结算撑过的天数和站数。" },
];

export const ENDING_LIST: Ending[] = [
  { key: "orig_win", name: "逃出这个家", desc: "原始版 · 撑过 5 天" },
  { key: "orig_call", name: "正义报警", desc: "原始版 · 报警，警察把妈妈带走" },
  { key: "revert_early", name: "小小年纪成功逃家", desc: "反转版 · 3650 天之前就跑" },
  { key: "revert_caught", name: "门口被抓", desc: "反转版 · 拖到 18 岁才跑" },
  { key: "revert_call", name: "报警反被抓", desc: "反转版 · 报警，抓的是你" },
  { key: "revert_cheat", name: "被当成作弊打死", desc: "反转版 · 高考 700 分以上" },
  { key: "revert_repeat", name: "考上本科却失去自由", desc: "反转版 · 高考 400–699" },
  { key: "revert_college", name: "成绩一般反而自由", desc: "反转版 · 高考 200–399" },
  { key: "revert_free", name: "考砸反而没人管", desc: "反转版 · 高考 200 以下" },
  { key: "hard_win", name: "困难模式通关", desc: "困难版 · 撑过 10 天" },
  { key: "school_win", name: "顺利毕业", desc: "校园版 · 上完 10 节课" },
  { key: "school_call", name: "报警被转接", desc: "校园版 · 110 打给了班主任" },
  { key: "phone_win", name: "手机放下", desc: "手机版 · 撑过 6 天" },
  { key: "phone_call", name: "没人当真", desc: "手机版 · 报警时还在刷手机" },
  { key: "storm_win", name: "雨停了", desc: "停电版 · 撑过 7 个雨夜" },
  { key: "storm_call", name: "线路占线", desc: "停电版 · 暴雨夜报警没人来" },
  { key: "satellite", name: "Satellite Assistance", desc: "停电版 · 停电夜卫星求助获救" },
  { key: "summer_win", name: "暑假过完了", desc: "暑假版 · 撑过 15 天" },
  { key: "summer_call", name: "被劝回家", desc: "暑假版 · 报警说不想在家过暑假" },
  { key: "newyear_win", name: "年过完了", desc: "过年版 · 撑过 7 天" },
  { key: "newyear_call", name: "被围着教育", desc: "过年版 · 大过年报警" },
  { key: "winter_win", name: "寒假过完了", desc: "寒假版 · 撑过 12 天" },
  { key: "winter_call", name: "雪夜被劝回", desc: "寒假版 · 报警，警察让你回家" },
  { key: "checkup_win", name: "档案上写着正常", desc: "体检版 · 撑过 3 天" },
  { key: "checkup_call", name: "电话被夺走", desc: "体检版 · 报警时手机被抢" },
  { key: "parentmeet_win", name: "家长会散场", desc: "家长会版 · 撑过 4 天" },
  { key: "parentmeet_call", name: "先跟老师说", desc: "家长会版 · 报警被挂断" },
  { key: "hard_call", name: "被当恶作剧", desc: "困难版 · 报警没人来救" },
  { key: "limit_win", name: "极限模式通关", desc: "极限版 · 撑过 5 天" },
  { key: "limit_call", name: "报警被爸爸逮住", desc: "极限版 · 报警，接电话的是爸爸" },
  { key: "limit_die", name: "被皮带打死", desc: "极限版 · 考 0 分" },
  { key: "died", name: "被打死", desc: "血条归零" },
  { key: "paradox", name: "祖父悖论", desc: "作者模式跳到还没出生的年代" },
  { key: "egg", name: "受精卵体外死亡", desc: "作者模式跳到负数（原始版）" },
  { key: "run_win", name: "终点站", desc: "跑路版 · 过三站，走出城" },
  { key: "run_die", name: "倒在路上", desc: "跑路版 · 站台上血条归零" },
  { key: "run_rich", name: "攒够了也不走", desc: "跑路版 · 钱够 60 还留在家里" },
  { key: "endless_die", name: "倒在站台上", desc: "无尽版 · 血条归零" },
  { key: "run_hot", name: "坐过站", desc: "跑路版 · 终点站不下车，一路坐进很热的地方" },
  { key: "run_call", name: "报警了，但没人送你走", desc: "跑路版 · 报警，警察来了也没人管" },
];

export const EVENTS: GameEvent[] = [
  { hp: 5, text: "妈妈接了个电话，出门半小时。你趴在桌上，喘了口气。" },
  { hp: 5, text: "邻居阿姨敲门，塞给你一包饼干。你没敢说谢谢。" },
  { hp: -5, text: "妈妈翻你的书包，翻出一张皱巴巴的测验卷，又数落了你一顿。" },
  { hp: 0, text: "楼下有人放歌，你趴在窗台上听完了整首。这一刻没人管你。" },
  { hp: -8, text: "半夜停电，你摸黑找手电筒，膝盖磕在桌角上。" },
  { hp: 3, text: "你在作业本背面偷偷画了一扇门，画完心里松了一点。" },
  { hp: 0, text: "妈妈突然问你：你是不是想离开这个家？你没敢回答。" },
  { hp: 4, text: "雨下了一整天，妈妈没来查作业，你睡了个囫囵觉。" },
];

export function getEnding(key: string): Ending {
  for (const e of ENDING_LIST) {
    if (e.key === key) {
      return e;
    }
  }
  const fallback: Ending = { key: key, name: key, desc: '' };
  return fallback;
}

export function totalEndings(): number {
  return ENDING_LIST.length;
}
