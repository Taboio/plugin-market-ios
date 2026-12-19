#!/usr/bin/env python3
"""每天抓 awesome-muse-skills 最新 skills.json，更新云端清单。

- data/skills.json：市场数据（保留已有中文简介 zh；新技能 zh 为空，
  App 打开时用 iOS 系统翻译按手机语言补译简介并缓存）
- data/manifest.json：分类表补新分类、更新 updatedAt
- 新技能完整内容：App 详情走配对 API /api/skill 全文缓存接口实时拉
  SKILL.md 全文并按系统语言翻译，不用等重新打包；下次打包时
  make_icon.py 把全部技能全文打进离线包。
已装列表 installed / 动态 feed 不动，那是各自 Muse 通过配对 API 更新的。
有变化才写文件，GitHub Actions 据此决定是否提交。
"""
import json
import os
import sys
import urllib.request
from datetime import datetime, timezone, timedelta

ROOT = os.path.join(os.path.dirname(__file__), "..")
UPSTREAM = "https://raw.githubusercontent.com/aicodedecode/awesome-muse-skills/main/skills.json"


def load(path, default):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return default


def main():
    with urllib.request.urlopen(UPSTREAM, timeout=60) as r:
        upstream = json.load(r)
    if not isinstance(upstream, list) or len(upstream) < 100:
        print("upstream data looks wrong, abort", file=sys.stderr)
        return 1

    skills_path = os.path.join(ROOT, "data", "skills.json")
    manifest_path = os.path.join(ROOT, "data", "manifest.json")
    old_skills = load(skills_path, [])
    zh_map = {s["name"]: s.get("zh", "") for s in old_skills if s.get("zh")}

    new_skills = [{
        "name": s["name"],
        "category": s.get("category", ""),
        "description": s.get("description", ""),
        "zh": zh_map.get(s["name"], ""),
    } for s in upstream]

    manifest = load(manifest_path, {})
    categories = manifest.get("categories", {})
    for s in new_skills:
        categories.setdefault(s["category"], s["category"])
    manifest["categories"] = categories
    # 同步更新 App 内置兜底快照（已装/动态清空，不带任何人账号）
    bundled = dict(manifest)
    bundled["installed"] = []
    bundled["feed"] = []
    bundled["pages"] = []

    changed = new_skills != old_skills
    if not changed:
        print(f"no change: {len(new_skills)} skills")
        return 0

    cst = timezone(timedelta(hours=8))
    manifest["updatedAt"] = datetime.now(cst).strftime("%Y-%m-%d %H:%M")
    with open(skills_path, "w", encoding="utf-8") as f:
        json.dump(new_skills, f, ensure_ascii=False, separators=(",", ":"))
    with open(manifest_path, "w", encoding="utf-8") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=1)
    with open(os.path.join(ROOT, "PluginMarket", "skills.json"), "w", encoding="utf-8") as f:
        json.dump(new_skills, f, ensure_ascii=False, separators=(",", ":"))
    with open(os.path.join(ROOT, "PluginMarket", "manifest.json"), "w", encoding="utf-8") as f:
        json.dump(bundled, f, ensure_ascii=False, indent=1)
    old_names = {s["name"] for s in old_skills}
    added = [s["name"] for s in new_skills if s["name"] not in old_names]
    print(f"updated: {len(old_skills)} -> {len(new_skills)} skills, added {len(added)}: {added[:20]}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
