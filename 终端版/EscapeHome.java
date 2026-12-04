import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;

/**
 * 逃家游戏 · 终端版
 * 单文件、零依赖，java -jar 逃家游戏.jar 直接玩。
 * 内容（14 个难度 / 40 个结局 / 事件池）从网页版 v1.28.1 抽取，规则为重写。
 */
public class EscapeHome {

    static final String VERSION = "1.0.0";
    static final String RES = "/gamedata.txt";

    static class Mode {
        String key, label, intro, note;
        int hp = 100, goal = 5;
    }

    static final Map<String, Mode> MODES = new LinkedHashMap<>();
    static final Map<String, String[]> ENDINGS = new LinkedHashMap<>(); // key -> {name, desc}
    static final List<int[]> EVENT_HP = new ArrayList<>();
    static final List<String> EVENT_TXT = new ArrayList<>();

    static final Random R = new Random();

    static final String C_RESET = "\u001B[0m", C_DIM = "\u001B[2m", C_RED = "\u001B[31m",
            C_GREEN = "\u001B[32m", C_YELLOW = "\u001B[33m", C_CYAN = "\u001B[36m", C_BOLD = "\u001B[1m";

    static boolean color = true;

    public static void main(String[] args) throws Exception {
        if (args.length > 0 && args[0].equals("--no-color")) color = false;
        load();

        banner();
        Mode m = pickMode();
        if (m == null) return;

        Game g = new Game(m);
        g.run();
    }

    static String c(String s, String code) {
        return color ? code + s + C_RESET : s;
    }

    static void banner() {
        System.out.println();
        System.out.println(c("  逃家游戏 · 终端版  v" + VERSION, C_BOLD));
        System.out.println(c("  撑到 18 岁，名下有套房，就能逃出去。", C_DIM));
        System.out.println();
    }

    /* ---------------- 数据 ---------------- */

    static void load() throws IOException {
        InputStream in = EscapeHome.class.getResourceAsStream(RES);
        if (in == null) throw new IOException("找不到数据文件 " + RES);
        BufferedReader br = new BufferedReader(new InputStreamReader(in, StandardCharsets.UTF_8));
        String line;
        while ((line = br.readLine()) != null) {
            if (line.isBlank() || line.startsWith("#")) continue;
            String[] p = line.split("\\|", -1);
            switch (p[0]) {
                case "M": {
                    Mode m = new Mode();
                    m.key = p[1]; m.label = p[2];
                    m.hp = Integer.parseInt(p[3]); m.goal = Integer.parseInt(p[4]);
                    m.intro = p[5]; m.note = p.length > 6 ? p[6] : "";
                    MODES.put(m.key, m);
                    break;
                }
                case "E":
                    ENDINGS.put(p[1], new String[]{p[2], p[3]});
                    break;
                case "V":
                    EVENT_HP.add(new int[]{Integer.parseInt(p[1])});
                    EVENT_TXT.add(p[2]);
                    break;
                default:
            }
        }
        br.close();
    }

    static Mode pickMode() throws IOException {
        List<Mode> list = new ArrayList<>(MODES.values());
        System.out.println(c("  选一个难度：", C_BOLD));
        for (int i = 0; i < list.size(); i++) {
            Mode m = list.get(i);
            System.out.printf("  %s%2d%s  %-6s %s%n",
                    c("", C_CYAN), i + 1, c("", C_RESET), m.label,
                    c("目标 " + m.goal + " 天 · 初始 " + m.hp + " 血", C_DIM));
        }
        System.out.println();
        while (true) {
            System.out.print("  输入编号（直接回车＝原始版，q 退出）：");
            String s = readLine();
            if (s == null) return null;
            s = s.trim();
            if (s.equalsIgnoreCase("q")) return null;
            if (s.isEmpty()) return list.get(0);
            try {
                int n = Integer.parseInt(s);
                if (n >= 1 && n <= list.size()) return list.get(n - 1);
            } catch (NumberFormatException ignored) { }
            System.out.println(c("  没有这个编号，再输一次。", C_RED));
        }
    }

    private static BufferedReader STDIN;

    static String readLine() {
        try {
            if (STDIN == null) STDIN = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8));
            return STDIN.readLine();
        } catch (IOException e) {
            return null;
        }
    }

    /* ---------------- 游戏 ---------------- */

    static class Game {
        final Mode m;
        int hp, max, day = 0, money = 20, bread = 0;
        boolean restToday = false, phoneToday = false, dead = false;

        Game(Mode m) {
            this.m = m; this.hp = m.hp; this.max = m.hp;
        }

        void run() {
            System.out.println();
            System.out.println(c("  ── " + m.label + " ──", C_BOLD));
            System.out.println("  " + m.intro);
            if (!m.note.isEmpty()) System.out.println(c("  " + m.note, C_DIM));
            System.out.println();

            while (!dead) {
                renderStatus();
                String act = askAction();
                if (act == null) { System.out.println(c("\n  你关掉了窗口。", C_DIM)); return; }

                switch (act) {
                    case "1": exam(); break;
                    case "2": rest(); break;
                    case "3": work(); break;
                    case "4": phone(); break;
                    case "5": {
                        if (runAway()) continue; // 逃跑失败，天数不推进
                        break;
                    }
                    case "6": shop(); continue;
                    case "7": callPolice(); return;
                    case "q": System.out.println(c("\n  你退出了。", C_DIM)); return;
                    default: System.out.println(c("  没有这个选项。", C_RED)); continue;
                }

                if (dead) break;
                day++;
                if (day > m.goal) { win(); return; }
                dailyEvent();
                if (hp <= 0) { die(); return; }
            }
        }

        void renderStatus() {
            int filled = Math.max(0, Math.min(20, hp * 20 / Math.max(1, max)));
            StringBuilder bar = new StringBuilder();
            for (int i = 0; i < 20; i++) bar.append(i < filled ? "█" : "·");
            String hpc = hp <= max / 4 ? C_RED : (hp <= max / 2 ? C_YELLOW : C_GREEN);
            System.out.println();
            System.out.println(c("  ── 第 " + day + " 天 / 共 " + m.goal + " 天 ──", C_DIM));
            System.out.println("  血条 " + c(bar.toString(), hpc) + " " + c(String.valueOf(hp), hpc)
                    + "   金币 " + money + (bread > 0 ? "   面包 " + bread : ""));
        }

        String askAction() {
            System.out.println();
            System.out.println("  1 考试   2 睡觉   3 打工   4 刷手机   5 逃跑   6 小卖部   7 报警   q 退出");
            System.out.print("  做什么：");
            String s = readLine();
            return s == null ? null : s.trim().toLowerCase();
        }

        void say(String text, String tone) {
            String code = switch (tone) {
                case "good" -> C_GREEN;
                case "bad" -> C_RED;
                case "day" -> C_YELLOW;
                default -> C_DIM;
            };
            System.out.println();
            System.out.println("  " + c(text, code));
        }

        void hurt(int d) {
            hp -= d;
            if (hp < 0) hp = 0;
        }

        /* --- 行动 --- */

        void exam() {
            int score = 25 + R.nextInt(76); // 25 ~ 100
            if (score == 0) { }
            if (score < 60) {
                int d = score < 30 ? 18 : 12;
                hurt(d);
                say("考了 " + score + " 分。卷子被拍在桌上，扣 " + d + " 血。", "bad");
            } else if (score >= 90) {
                hp = Math.min(max, hp + 12);
                say("考了 " + score + " 分。妈妈难得没说话，你喘了口气，+12 血。", "good");
            } else {
                hp = Math.min(max, hp + 6);
                say("考了 " + score + " 分，勉强过关，+6 血。", "good");
            }
        }

        void rest() {
            if (restToday) { say("你已经睡过一觉了，白天再躺只会被踹门。", "day"); hurt(3); return; }
            restToday = true;
            int h = Math.min(10, max - hp);
            hp += h;
            say("你把自己埋进被子里，睡到中午。+" + h + " 血。", "good");
        }

        void work() {
            if (money >= 200) { say("你已经攒够钱了，没必要再干这一趟。", "day"); return; }
            money += 40; hurt(5);
            say("在楼下便利店搬了三小时货，老板塞给你 40 块。-5 血。", "day");
        }

        void phone() {
            if (phoneToday) { say("手机没电了。", "day"); return; }
            phoneToday = true;
            int h = Math.min(6, max - hp);
            hp += h;
            say("你蹲在厕所刷了半小时视频，像别人家的小孩一样。+" + h + " 血。", "good");
        }

        boolean runAway() { // true = 没跑成，天不推进
            hurt(20);
            say("你刚把门拉开一条缝，就被拽回来，抄起拖鞋打了一顿。-20 血，这一天白过。", "bad");
            if (hp <= 0) { die(); }
            return true;
        }

        void shop() {
            System.out.println();
            System.out.println("  小卖部：1 面包 15 元（+12 血）   2 药 40 元（+25 血）   0 不买了");
            System.out.print("  买什么：");
            String s = readLine();
            if (s == null) return;
            switch (s.trim()) {
                case "1":
                    if (money < 15) { say("钱不够。", "day"); return; }
                    money -= 15; bread++;
                    say("买了一个面包，先揣兜里。", "day");
                    if (bread > 0) { bread--; int h = Math.min(12, max - hp); hp += h; say("你蹲在楼道里吃完了。+" + h + " 血。", "good"); }
                    break;
                case "2":
                    if (money < 40) { say("钱不够。", "day"); return; }
                    money -= 40; int h = Math.min(25, max - hp); hp += h;
                    say("买了盒退烧药，硬吞下去。+" + h + " 血。", "good");
                    break;
                default:
            }
        }

        void callPolice() {
            say("你拨通了 110，把地址说清楚了。", "day");
            String key = m.key + "_call";
            endWith(key, "orig_call");
        }

        void dailyEvent() {
            restToday = false; phoneToday = false;
            if (R.nextDouble() > 0.55 || EVENT_TXT.isEmpty()) return;
            int i = R.nextInt(EVENT_TXT.size());
            int d = EVENT_HP.get(i)[0];
            hp = Math.min(max, hp + d);
            if (hp < 0) hp = 0;
            String tail = d > 0 ? "+" + d + " 血" : (d < 0 ? d + " 血" : "什么也没变");
            say(EVENT_TXT.get(i) + "（" + tail + "）", d >= 0 ? "day" : "bad");
        }

        /* --- 结局 --- */

        void win() {
            endWith(m.key + "_win", null);
        }

        void die() {
            dead = true;
            System.out.println();
            System.out.println(c("  血条见底。你倒在床边，耳朵里全是自己的心跳。", C_RED));
            System.out.println(c("  结局：没撑到 18 岁。", C_BOLD));
            System.out.println(c("  （" + m.label + " · 第 " + day + " 天）", C_DIM));
            System.out.println();
        }

        void endWith(String key, String fallback) {
            String[] e = ENDINGS.get(key);
            if (e == null && fallback != null) e = ENDINGS.get(fallback);
            System.out.println();
            if (e != null) {
                System.out.println(c("  结局达成：" + e[0], C_BOLD));
                System.out.println(c("  " + e[1], C_DIM));
            } else {
                System.out.println(c("  结局达成：" + key, C_BOLD));
            }
            int total = ENDINGS.size();
            System.out.println(c("  本作共 " + total + " 个结局，你解锁了其中一个。", C_DIM));
            System.out.println();
        }
    }
}
