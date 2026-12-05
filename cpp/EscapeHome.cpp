// 逃家游戏 · C++ 版（Escape from Home / C++17）
// Copyright (c) 2026 Sobsh562u
// SPDX-License-Identifier: MIT
//
// 与 C 版 / Python 版 / 网页版同一套规则、同一套存档字段（packVersion 2）。
// 六个难度：原始 / 反转 / 困难 / 极限 / 跑路 / 无尽。
//
// 编译：
//   g++ -std=c++17 -O2 -o escape-home EscapeHome.cpp
//   cmake -S . -B build && cmake --build build -j
//
// 直接指定难度跳过菜单：
//   ./escape-home -m orig | revert | hard | limit | run | endless

#include <algorithm>
#include <chrono>
#include <cstring>
#include <cctype>
#include <cstdlib>
#include <ctime>
#include <fstream>
#include <iostream>
#include <random>
#include <sstream>
#include <string>

// 手写 clamp，不用 std::clamp，老编译器（C++11）也能过
static int clampInt(int v, int lo, int hi) { return v < lo ? lo : (v > hi ? hi : v); }


#include <vector>

#ifdef _WIN32
#include <windows.h>
#endif

namespace {

constexpr int kMaxLog = 80;

enum class Mode { Orig, Revert, Hard, Limit, Run, Endless };

struct ModeInfo {
    const char* id;
    const char* label;
    int startHp;
    int maxHp;
    int targetDays;  // 0 = 不限
};

// 顺序与 C 版难度表一致
const ModeInfo kModes[] = {
    {"orig", "原始版", 100, 100, 5},
    {"revert", "反转版", 100, 100, 6570},
    {"hard", "困难版", 50, 50, 10},
    {"limit", "极限版", 100, 100, 5},
    {"run", "跑路版", 100, 100, 0},
    {"endless", "无尽版", 100, 100, 0},
};

std::mt19937& rng() {
    static std::mt19937 engine([] {
        std::random_device rd;
        std::seed_seq seq{rd(), rd(), rd(), static_cast<unsigned>(std::time(nullptr))};
        return std::mt19937(seq);
    }());
    return engine;
}

int rnd(int n) {  // [0, n)
    if (n <= 1) return 0;
    std::uniform_int_distribution<int> dist(0, n - 1);
    return dist(rng());
}

std::string readLine() {
    std::string line;
    if (!std::getline(std::cin, line)) return "";
    while (!line.empty() && (line.back() == '\r' || line.back() == '\n')) line.pop_back();
    return line;
}

std::string trim(std::string s) {
    const char* ws = " \t\r\n";
    const auto b = s.find_first_not_of(ws);
    if (b == std::string::npos) return "";
    const auto e = s.find_last_not_of(ws);
    return s.substr(b, e - b + 1);
}

std::string stripQuotes(std::string s) {
    if (s.size() >= 2 && (s.front() == '"' || s.front() == '\'') && s.back() == s.front()) {
        return s.substr(1, s.size() - 2);
    }
    return s;
}

std::string nowString() {
    std::time_t t = std::time(nullptr);
    std::tm tmv{};
#ifdef _WIN32
    localtime_s(&tmv, &t);
#else
    localtime_r(&t, &tmv);
#endif
    char buf[32];
    std::strftime(buf, sizeof buf, "%Y-%m-%d %H:%M:%S", &tmv);
    return buf;
}

std::string jsonEscape(const std::string& in) {
    std::string out;
    for (char c : in) {
        switch (c) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\n': out += "\\n"; break;
            case '\t': out += "\\t"; break;
            default: out += c;
        }
    }
    return out;
}

void line() { std::cout << "==============================\n"; }

// ---- 存档里取字段（够用的极简解析，和 C 版同一策略）----
bool findInt(const std::string& s, const std::string& key, int& out) {
    const std::string needle = "\"" + key + "\"";
    auto p = s.find(needle);
    if (p == std::string::npos) return false;
    p = s.find(':', p + needle.size());
    if (p == std::string::npos) return false;
    ++p;
    while (p < s.size() && (s[p] == ' ' || s[p] == '\t')) ++p;
    bool neg = false;
    if (p < s.size() && s[p] == '-') { neg = true; ++p; }
    if (p >= s.size() || !std::isdigit(static_cast<unsigned char>(s[p]))) return false;
    long long v = 0;
    while (p < s.size() && std::isdigit(static_cast<unsigned char>(s[p]))) {
        v = v * 10 + (s[p] - '0');
        ++p;
    }
    out = static_cast<int>(neg ? -v : v);
    return true;
}

bool findString(const std::string& s, const std::string& key, std::string& out) {
    const std::string needle = "\"" + key + "\"";
    auto p = s.find(needle);
    if (p == std::string::npos) return false;
    p = s.find('"', s.find(':', p + needle.size()));
    if (p == std::string::npos) return false;
    const auto e = s.find('"', p + 1);
    if (e == std::string::npos) return false;
    out = s.substr(p + 1, e - p - 1);
    return true;
}

// ==================== 局面 ====================

class Game {
public:
    explicit Game(const ModeInfo& info) : mode_(info) {
        hp_ = info.startHp;
        maxHp_ = info.maxHp;
    }

    void run();

private:
    const ModeInfo& mode_;
    int hp_ = 100;
    int maxHp_ = 100;
    int day_ = 0;
    int money_ = 0;
    int stage_ = 0;  // 0 家里 / 1 幼儿园 / 2 学校 / 3 大学 / 4 终点站
    int loop_ = 1;   // 无尽版第几圈
    std::vector<std::string> log_;

    bool isMode(const char* id) const { return std::strcmp(mode_.id, id) == 0; }
    bool stationMode() const { return isMode("run") || isMode("endless"); }
    bool endless() const { return isMode("endless"); }
    int taxiFare() const { return 10 + (endless() ? (loop_ - 1) * 5 : 0); }
    int stageCount() const { return stage_ > 0 ? (loop_ - 1) * 4 + stage_ : 0; }

    void record(const std::string& s) {
        if (log_.size() < kMaxLog) log_.push_back(s);
    }

    void clampHp() { hp_ = clampInt(hp_, 0, maxHp_); }

    // 考试 ---------------------------------------------------------------
    struct Exam {
        int deltaHp = 0;
        bool instantDeath = false;
        std::string ending;
        std::string line;
    };

    Exam exam(int score) const;
    bool tryEscape();          // 返回 true = 游戏直接结束
    bool leaveHome();          // 跑路版：攒钱出门，返回 true = 当场死亡
    void passStation(bool taxi, const std::string& dayHead);
    void callPolice();
    void gaokao();

    void exportSave();
    bool importSave(const std::string& path);
};

Game::Exam Game::exam(int score) const {
    Exam r;
    if (isMode("orig")) {
        if (score == 0) { r.deltaHp = -40; r.line = "妈妈：你怎么考了鸭蛋？！？"; }
        else if (score < 60) { r.deltaHp = -15; r.line = "妈妈：你怎么又考砸了？！"; }
        else { r.deltaHp = 10; r.line = "妈妈：这次考得不错，奖励你！"; }
    } else if (isMode("revert")) {
        if (score < 60) {
            static const int pool[5] = {20, 40, 60, 80, 100};
            r.deltaHp = pool[rnd(5)];
            r.line = "妈妈大喜！考砸了她反而放心，加血！";
        } else {
            static const int pool[5] = {20, 40, 60, 80, 10000};
            r.deltaHp = -pool[rnd(5)];
            r.line = "妈妈暴怒！考好了她怕你太优秀，扣血！";
        }
    } else if (isMode("hard")) {
        if (score == 0) { r.deltaHp = -25; r.line = "妈妈：鸭蛋？！跪墙角！"; }
        else if (score < 60) { r.deltaHp = -15; r.line = "妈妈：又不及格！"; }
        else if (score < 90) { r.deltaHp = 5; r.line = "妈妈：还行，别骄傲。"; }
        else { r.deltaHp = 8; r.line = "妈妈：不错。"; }
    } else if (stationMode()) {
        if (score == 0) { r.deltaHp = -40; r.line = "妈妈：鸭蛋？跪下！"; }
        else if (score < 60) { r.deltaHp = -15; r.line = "妈妈：又不及格，一分钱都别想要。"; }
        else { r.deltaHp = 0; r.line = "妈妈：考得还行。"; }
    } else {  // limit
        if (score == 0) {
            r.instantDeath = true;
            r.ending = "被皮带打死";
            r.line = "爸爸：你竟然考零蛋？！爸爸解下皮带……啪啪啪——皮带打死，血再多也没用。";
            return r;
        }
        r.deltaHp = -(100 - score);
        r.line = score < 60 ? "爸爸：这么点分？皮带伺候！" : "爸爸：还算像样，皮带放下了。";
    }
    return r;
}

bool Game::tryEscape() {
    if (isMode("orig")) {
        hp_ -= 20;
        std::cout << "你想走出这个家门，刚把门拉开一条缝，妈妈一把把你拽回来，抄起拖鞋就打——扣 20 血。\n";
        return false;
    }
    if (isMode("revert")) {
        if (day_ < 3650) {
            std::cout << "你太小了，妈妈根本追不上，你跑掉了！\n";
            line();
            std::cout << "结局达成：小小年纪成功逃家\n";
            line();
            return true;
        }
        if (day_ < 6570) {
            std::cout << "半大孩子，跑了又回来了。\n";
            return false;
        }
        std::cout << "都 18 岁了才跑？妈妈就在门口等着，当场抓回。\n";
        line();
        std::cout << "结局达成：门口被抓\n";
        line();
        return true;
    }
    if (isMode("hard")) {
        if (rnd(100) < 20) {
            hp_ -= 10;
            std::cout << "天没黑你不敢跑，被妈妈抓个正着，扣 10 血！\n";
        } else {
            hp_ -= 5;
            std::cout << "黑灯瞎火跑出门，又冷又饿，扣 5 血。\n";
        }
        return false;
    }
    hp_ -= 5;
    std::cout << "你没跑，但爸爸盯着你写作业到半夜，扣 5 血。\n";
    return false;
}

bool Game::leaveHome() {
    if (money_ >= 60) {
        money_ -= 60;
        std::cout << "你把 50 块塞进售票窗口，又给了弟弟 10 块。弟弟数了数，没吭声，把门开了一条缝。\n";
        std::cout << "你走出家门，夜风灌进领口，公交站牌就在街口。\n";
        std::cout << "从这里开始：输入「等」等公交（免费，但那几站都是熟人），输入「打车」花 10 块直接过站。\n";
        stage_ = 1;
        return false;
    }
    if (money_ >= 50) {
        hp_ -= 10;
        std::cout << "你攥着 50 块去买票，弟弟横在门口：没好处费，别想走。扣 10 血。\n";
        return hp_ <= 0;
    }
    hp_ -= 20;
    std::cout << "你想走出这个家门，刚把门拉开一条缝，妈妈一把把你拽回来，抄起拖鞋就打——扣 20 血。\n";
    return hp_ <= 0;
}

void Game::passStation(bool taxi, const std::string&) {
    int hurt = (stage_ == 1) ? 20 : (stage_ == 2 ? 30 : 40);
    hurt += loop_ > 0 ? (loop_ - 1) * 10 : 0;
    int safe = (stage_ == 1) ? 25 : (stage_ == 2 ? 20 : 15);
    safe -= loop_ > 0 ? (loop_ - 1) * 5 : 0;
    if (safe < 5) safe = 5;

    if (taxi) {
        std::cout << "你招手拦了辆出租，塞过去 10 块，司机一脚油门直接把你送过这一站。\n";
    } else if (stage_ == 1) {
        std::cout << "站台边上蹲着一群小孩，尖叫着绕着你跑，声音直接钻进脑子里。\n";
        if (rnd(100) < safe) {
            std::cout << "你从孩子堆里挤了过去，衣服被拽歪了，人没事。\n";
        } else {
            std::cout << "被一群小孩缠住，吵得头都要裂了，扣 " << hurt << " 血。\n";
            hp_ -= hurt;
        }
    } else if (stage_ == 2) {
        std::cout << "你小学的班主任正站在站牌底下，一眼就认出你了。\n";
        if (rnd(100) < safe) {
            std::cout << "你把帽檐压得很低贴着墙走，班主任正忙着训别的学生，没追上来。\n";
        } else {
            std::cout << "老师一把揪住你：逃学？跟我回办公室！扣 " << hurt << " 血。\n";
            hp_ -= hurt;
        }
    } else {
        std::cout << "你哥在站台上抽烟，看见你，把烟一扔就冲过来。\n";
        if (rnd(100) < safe) {
            std::cout << "公交刚好进站，你混在人堆里挤上去，你哥扑了个空。\n";
        } else {
            std::cout << "被你哥一把按住，扣 " << hurt << " 血。\n";
            hp_ -= hurt;
        }
    }
    if (hp_ <= 0) return;
    ++stage_;
    if (stage_ == 4) {
        std::cout << "车报站：终点站到了。车门开着，外面是凉的夜风。\n";
        std::cout << "下车就走——这一步是真的出城。要是继续坐着不动，就坐过站了。\n\n";
        return;
    }
    std::cout << "过了这一站，下一站：" << (stage_ == 2 ? "学校站" : "大学站") << "。\n\n";
}

void Game::callPolice() {
    std::cout << "\n";
    if (isMode("orig")) {
        std::cout << "你拨通了 110……\n"
                  << "警察问清地址，几分钟后警车停在楼下。\n"
                  << "警察把你妈妈带走了。\n"
                  << "你名下有房，明天 18 岁生日——自由了。\n";
        line();
        std::cout << "隐藏结局达成：正义报警\n";
        line();
    } else if (isMode("revert")) {
        std::cout << "你拨通了 110……\n警察来了，把你抓走了。\n";
        line();
        std::cout << "结局达成：报警反被抓\n";
        line();
    } else if (isMode("hard")) {
        std::cout << "你拨通 110，警察说：小孩子别乱打电话！\n";
        line();
        std::cout << "结局达成：被当成恶作剧，没人来救你\n";
        line();
    } else if (isMode("run")) {
        std::cout << "你拨通 110，接电话的是派出所。\n"
                  << "警察：你妈又打你了？这个月第几次了。\n"
                  << "警察：我们过去一趟，但你要不要考虑先离开那个家？\n"
                  << "电话挂了。楼下的车灯闪了一下，又灭了。\n";
        line();
        std::cout << "结局达成：报警了，但没人送你走\n";
        line();
    } else {
        std::cout << "你拨通 110，接电话的是爸爸。\n爸爸：还敢报警？回家再说。\n";
        line();
        std::cout << "结局达成：报警被爸爸逮住\n";
        line();
    }
}

void Game::gaokao() {
    const int score = rnd(751);
    std::cout << "高考！你考了 " << score << " 分！\n";
    line();
    if (score >= 700) {
        std::cout << "妈妈：考这么高？肯定作弊！拿鸡毛掸子追着打。\n"
                  << "结局达成：考太高被当成作弊打死了\n";
    } else if (score >= 400) {
        std::cout << "本科——但妈妈逼你复读，关在家里不许出门。\n"
                  << "结局达成：考上本科却失去自由\n";
    } else if (score >= 200) {
        std::cout << "大专。妈妈懒得管你了，你搬出去住。\n"
                  << "结局达成：成绩一般反而自由了\n";
    } else {
        std::cout << "妈妈气到晕倒，没人管你了。\n"
                  << "结局达成：考砸反而没人管，自由了\n";
    }
    line();
}

void Game::exportSave() {
    if (hp_ <= 0) {
        std::cout << "这局已经结束了，重新开一局再导出吧。\n";
        return;
    }
    const std::string name =
        std::string("逃家游戏存档-") + mode_.label + "-第" + std::to_string(day_) + "天.json";
    std::ofstream f(name, std::ios::binary);
    if (!f) {
        std::cout << "文件写不进去（可能没有写权限）。\n";
        return;
    }
    f << "{\n";
    f << "  \"game\": \"逃家游戏 Escape from Home\",\n";
    f << "  \"packVersion\": 2,\n";
    f << "  \"mode\": \"" << mode_.id << "\",\n";
    f << "  \"modeLabel\": \"" << mode_.label << "\",\n";
    f << "  \"day\": " << day_ << ",\n";
    f << "  \"hp\": " << hp_ << ",\n";
    f << "  \"max\": " << maxHp_ << ",\n";
    f << "  \"savedAt\": \"" << nowString() << "\",\n";
    if (stationMode()) {
        f << "  \"money\": " << money_ << ",\n";
        f << "  \"stage\": " << stage_ << ",\n";
    }
    f << "  \"log\": [\n";
    for (std::size_t i = 0; i < log_.size(); ++i) {
        f << "    {\"t\": \"" << jsonEscape(log_[i]) << "\", \"c\": \"\"}"
          << (i + 1 == log_.size() ? "" : ",") << "\n";
    }
    f << "  ]\n}\n";
    std::cout << "存档已导出：" << name << "\n";
    std::cout << "想接着玩：网页版点「导入存档」选它，或者下次开这个程序输入「导入」。\n";
}

bool Game::importSave(const std::string& path) {
    std::ifstream f(path, std::ios::binary);
    if (!f) {
        std::cout << "打不开这个文件：" << path << "\n";
        return false;
    }
    std::stringstream ss;
    ss << f.rdbuf();
    const std::string buf = ss.str();
    if (buf.empty() || buf.size() > 2000000) {
        std::cout << "这个文件大小不对劲，读不了。\n";
        return false;
    }
    if (buf.find("\"encrypted\"") != std::string::npos && buf.find("true") != std::string::npos) {
        std::cout << "这是带密码的加密存档，桌面版解不开。\n";
        std::cout << "去网页版导入它，或者导出时把密码留空再来。\n";
        return false;
    }
    int newDay = 0, newHp = 0;
    if (!findInt(buf, "day", newDay) || !findInt(buf, "hp", newHp)) {
        std::cout << "存档内容不对（缺天数或血条），导入失败。\n";
        return false;
    }
    int newMoney = 0, newStage = 0;
    findInt(buf, "money", newMoney);
    findInt(buf, "stage", newStage);
    std::string modeInPack;
    if (findString(buf, "mode", modeInPack) && modeInPack != mode_.id) {
        std::cout << "注意：这份存档是「" << modeInPack << "」，这里是「" << mode_.label
                  << "」，天数和血条照搬，规则按这边的来。\n";
    }
    day_ = newDay;
    hp_ = clampInt(newHp, 1, maxHp_);
    money_ = newMoney;
    stage_ = newStage;
    std::cout << "已导入：第 " << day_ << " 天，血条 " << hp_ << " / " << maxHp_ << "\n\n";
    return true;
}

void Game::run() {
    std::cout << "==== 逃家游戏 · " << mode_.label << " ====\n";
    if (isMode("run")) {
        std::cout << "血条 " << maxHp_
                  << "，不限天数。60 分以上考试给钱，攒够 60 块（车票 50 + 买通弟弟 10）就能出门。\n";
    } else if (endless()) {
        std::cout << "血条 " << maxHp_
                  << "，没有终点。一圈四站，跑到终点站就进下一圈，越往后扣血越狠、打车越贵。\n";
    } else {
        std::cout << "血条 " << mode_.startHp << "，目标撑过 " << mode_.targetDays << " 天。\n";
    }
    std::cout << "每天按回车考试；输入 跑 逃跑；110 报警；12345678 作者模式；导出 / 导入 读写存档。\n\n";

    for (;;) {
        std::string head;
        if (stationMode() && stage_ > 0) {
            const char* st = stage_ == 1 ? "幼儿园站"
                            : stage_ == 2 ? "学校站"
                            : stage_ == 3 ? "大学站" : "终点站";
            std::ostringstream oss;
            if (endless()) {
                oss << "———— 第 " << day_ << " 天 · 第 " << loop_ << " 圈 · " << st
                    << " · 钱 " << money_ << " 块 ————";
            } else {
                oss << "———— 第 " << day_ << " 天 · " << st << " · 钱 " << money_ << " 块 ————";
            }
            std::cout << oss.str() << "\n";
            if (stage_ >= 4) {
                std::cout << "走了（下车出城）/ 坐（再坐一站，会坐过站）：";
            } else {
                std::cout << "等（等车，不要钱）/ 打车（" << taxiFare() << " 块，直接过站）：";
            }
        } else {
            std::cout << "———— 第 " << day_ << " 天 ————\n";
            if (isMode("run")) {
                std::cout << "（钱 " << money_ << " 块）按回车考试 / 跑 / 110 / 12345678 / 导出 / 导入：";
            } else {
                std::cout << "按回车考试 / 跑 / 110 / 12345678 / 导出 / 导入：";
            }
        }

        std::string op = trim(readLine());

        // 无尽版终点站
        if (stationMode() && stage_ >= 4 && endless()) {
            if (op.empty() || op == "坐" || op == "继续" || op == "跑") {
                ++loop_;
                stage_ = 1;
                std::cout << "车门关上，你在终点站没下车——反正下一站还会来。\n";
                std::cout << "这是第 " << loop_ << " 圈。扣血更狠了，打车也涨到 " << taxiFare() << " 块。\n\n";
                continue;
            }
            std::cout << "无尽版只有一条路：坐（继续下一圈）。\n\n";
            continue;
        }

        // 跑路版终点站
        if (isMode("run") && stage_ >= 4) {
            if (op.empty() || op == "走了" || op == "下车") {
                line();
                std::cout << "你在终点站下了车。出城的公路在眼前展开，天亮的时候你已经不在这个城市了。\n";
                std::cout << "结局达成：终点站\n";
                line();
                break;
            }
            if (op == "坐" || op == "再坐一站" || op == "跑") {
                std::cout << "你没下车。车门关上，车一直往前开。\n";
                std::cout << "路边的树越来越少，车窗开始烫手，报站的声音也说不出站名了。\n";
                std::cout << "等你终于下来，脚下是一片晒得发白的地，墙上写着四个字：欢迎过站。\n";
                line();
                std::cout << "你坐过站了，并且这里没有回头的车。\n";
                std::cout << "结局达成：坐过站\n";
                line();
                break;
            }
            std::cout << "终点站只有两个选择：走了（下车出城）或者 坐（再坐一站）。\n\n";
            continue;
        }

        // 站台
        if (stationMode() && stage_ > 0) {
            if (op.empty() || op == "等") {
                passStation(false, head);
                if (hp_ <= 0) {
                    if (endless()) {
                        std::cout << "\n你的血条归零……你倒在站台上。\nGAME OVER —— 无尽版撑了 "
                                  << day_ << " 天、跑到第 " << loop_ << " 圈。\n";
                    } else {
                        std::cout << "\n你的血条归零……你倒在站台上。\nGAME OVER —— 没走出这条街。\n";
                    }
                    break;
                }
                std::cout << "血条 " << hp_ << " / " << maxHp_ << "，钱 " << money_ << " 块\n\n";
                continue;
            }
            if (op == "打车") {
                const int fare = taxiFare();
                if (money_ < fare) {
                    std::cout << "司机看了看你手里的钱，摆摆手开走了（这站要 " << fare
                              << " 块）。这一站只能等公交。\n\n";
                    continue;
                }
                money_ -= fare;
                passStation(true, head);
                if (hp_ <= 0) {
                    if (endless()) {
                        std::cout << "\n你的血条归零……你倒在站台上。\nGAME OVER —— 无尽版撑了 "
                                  << day_ << " 天、跑到第 " << loop_ << " 圈。\n";
                    }
                    break;
                }
                std::cout << "血条 " << hp_ << " / " << maxHp_ << "，钱 " << money_ << " 块\n\n";
                continue;
            }
            std::cout << "站台上只有两个选择：等（等车）或者 打车。\n\n";
            continue;
        }

        // 存档
        if (op == "导出" || op == "导出存档") {
            exportSave();
            std::cout << "\n";
            continue;
        }
        if (op == "导入" || op == "导入存档") {
            std::cout << "把存档文件拖进来，或者直接填路径（只认 .json）：";
            std::string p = trim(stripQuotes(trim(readLine())));
            if (p.empty()) {
                std::cout << "没填路径，继续玩当前这一局。\n\n";
                continue;
            }
            if (p.size() > 4 && p.substr(p.size() - 4) == ".zip") {
                std::cout << "桌面版读不了压缩包，先解压出里面的 存档.json 再导入。\n";
                continue;
            }
            importSave(p);
            continue;
        }

        // 作者模式
        if (op == "12345678") {
            if (stationMode()) {
                std::cout << "设置你现在有多少钱：";
                money_ = std::max(0, std::atoi(trim(readLine()).c_str()));
                std::cout << "作者模式：你有 " << money_ << " 块。（60 块才够车票加买通弟弟）\n\n";
                continue;
            }
            std::cout << "跳到第几天？（可以填负数！）：";
            day_ = std::atoi(trim(readLine()).c_str());
            if (day_ < 0) {
                std::cout << "\n";
                if (day_ <= -100) {
                    line();
                    std::cout << "你穿越到了 " << -day_ << " 年前……\n";
                    std::cout << "那时候你妈妈都还没出生，谁在逼你考试？\n";
                    std::cout << "结局达成：祖父悖论\n";
                    line();
                } else {
                    std::cout << "你还是个受精卵，在妈妈肚子里。没有卷子，也没有血条。\n";
                    line();
                    std::cout << "结局达成：受精卵体外死亡\n";
                    line();
                }
                break;
            }
            continue;
        }

        // 报警
        if (op == "110") {
            callPolice();
            break;
        }

        // 逃跑
        if (op == "跑") {
            if (stationMode()) {
                if (stage_ > 0) {
                    std::cout << "你已经在出门的路上了，站台上只能等车或者打车。\n\n";
                    continue;
                }
                if (leaveHome()) {
                    std::cout << "\n你的血条归零……你死了。\nGAME OVER —— 没走出这个家。\n";
                    break;
                }
                clampHp();
                std::cout << "血条 " << hp_ << " / " << maxHp_ << "，钱 " << money_ << " 块\n\n";
                continue;
            }
            if (tryEscape()) break;
            clampHp();
            std::cout << "血条 " << hp_ << " / " << maxHp_ << "\n";
            if (hp_ <= 0) {
                std::cout << "\n你的血条归零……你死了。\nGAME OVER —— 没撑到 18 岁。\n";
                break;
            }
            if (!isMode("orig")) {
                ++day_;
                record("第 " + std::to_string(day_ - 1) + " 天：跑了一次，血条 " + std::to_string(hp_));
            } else {
                record("第 " + std::to_string(day_) + " 天：跑了被抓回来，血条 " + std::to_string(hp_));
            }
            std::cout << "\n";
            continue;
        }

        // 达标结局
        if (mode_.targetDays > 0 && day_ >= mode_.targetDays && !isMode("revert")) {
            line();
            std::cout << "第 " << mode_.targetDays << " 天结束了，你还活着。18 岁生日，名下有房。\n";
            std::cout << "结局达成：逃出这个家\n";
            line();
            break;
        }
        if (isMode("revert") && day_ >= mode_.targetDays) {
            gaokao();
            break;
        }

        // 考试
        const int score = rnd(101);
        std::cout << "你考了 " << score << " 分。\n";
        Exam r = exam(score);
        std::cout << r.line << "\n";
        if (r.instantDeath) {
            line();
            std::cout << "结局达成：" << r.ending << "（强制结束）\n";
            line();
            break;
        }
        if (stationMode() && score >= 60) {
            const int give = score >= 90 ? (3 + rnd(3)) : (1 + rnd(3));
            money_ += give;
            std::cout << "妈妈：考得还行，赏你 " << give << " 块。（现在 " << money_ << " 块）\n";
            r.deltaHp = 0;
        }
        if (r.deltaHp < 0) std::cout << "扣 " << -r.deltaHp << " 血。\n";
        else if (r.deltaHp > 0) std::cout << "加 " << r.deltaHp << " 血。\n";
        hp_ += r.deltaHp;
        clampHp();
        std::cout << "血条 " << hp_ << " / " << maxHp_ << "\n";
        record("第 " + std::to_string(day_) + " 天：考了 " + std::to_string(score) + " 分，血条 " +
               std::to_string(hp_) + " / " + std::to_string(maxHp_));

        if (hp_ <= 0) {
            if (endless()) {
                std::cout << "\n你的血条归零……你倒在半路上。\n";
                std::cout << "GAME OVER —— 无尽版撑了 " << day_ << " 天、跑到第 " << loop_ << " 圈。\n";
            } else {
                std::cout << "\n你的血条归零……你死了。\nGAME OVER —— 没撑到 18 岁。\n";
            }
            break;
        }
        ++day_;
        std::cout << "\n";
    }

    std::cout << "\n本局：第 " << day_ << " 天，血条 " << hp_ << " / " << maxHp_;
    if (stationMode()) std::cout << "，钱 " << money_ << " 块，过了 " << stageCount() << " 站";
    std::cout << "。\n";
    std::cout << "要上榜就把成绩发到网页版（C++ 版不带联网，密钥不外置）。\n";
}

int pickMode() {
    std::cout << "选择难度：\n";
    for (int i = 0; i < 6; ++i) {
        std::cout << "  " << (i + 1) << ". " << kModes[i].label << "（" << kModes[i].id << "）\n";
    }
    std::cout << "输入编号或 id（默认 1）：";
    std::string s = trim(readLine());
    if (s.empty()) return 0;
    if (s.size() == 1 && s[0] >= '1' && s[0] <= '6') return s[0] - '1';
    for (int i = 0; i < 6; ++i) {
        if (s == kModes[i].id) return i;
    }
    std::cout << "没听懂，按 1（原始版）来。\n";
    return 0;
}

}  // namespace

int main(int argc, char** argv) {
#ifdef _WIN32
    SetConsoleOutputCP(CP_UTF8);
    SetConsoleCP(CP_UTF8);
#endif
    int idx = -1;
    for (int i = 1; i < argc; ++i) {
        const std::string a = argv[i];
        if ((a == "-m" || a == "--mode") && i + 1 < argc) {
            const std::string id = argv[++i];
            for (int k = 0; k < 6; ++k) {
                if (id == kModes[k].id) idx = k;
            }
        }
    }
    if (idx < 0) idx = pickMode();

    Game g(kModes[idx]);
    g.run();

    std::cout << "\n按回车键退出...";
    std::cin.get();
    return 0;
}
