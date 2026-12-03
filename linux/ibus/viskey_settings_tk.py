#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
"""
VisKey Settings & Macro Manager GUI for Linux — Tkinter fallback.

Used by viskey_settings.py when GTK 4 / libadwaita are not available.
Saves configuration to ~/.config/viskey/config.json, which is automatically read by ibus_viskey.py.
"""
import os
import sys
import threading
import tkinter as tk
import webbrowser
from tkinter import messagebox, ttk

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import viskey_settings_model as model  # noqa: E402
from viskey_version import VERSION  # noqa: E402

CONFIG_PATH = model.CONFIG_PATH
DEFAULT_CONFIG = model.DEFAULT_CONFIG


def load_config() -> dict:
    return model.load_config(CONFIG_PATH)


def save_config(cfg: dict) -> None:
    model.save_config(cfg, CONFIG_PATH)


class VisKeySettingsApp:
    def __init__(self, root: tk.Tk):
        self.root = root
        self.root.title("VisKey — Bảng Điều Khiển Bộ Gõ Tiếng Việt (Linux)")
        self.root.geometry("540x560")
        self.cfg = load_config()

        main = ttk.Frame(root, padding=16)
        main.pack(fill=tk.BOTH, expand=True)

        title = ttk.Label(main, text="Cấu hình Bộ gõ VisKey (Linux IBus)", font=("Sans", 14, "bold"))
        title.pack(anchor=tk.W, pady=(0, 12))

        # Input Method
        im_frame = ttk.Frame(main)
        im_frame.pack(fill=tk.X, pady=4)
        ttk.Label(im_frame, text="Kiểu gõ:", width=18).pack(side=tk.LEFT)
        self.im_var = tk.StringVar(value=self.cfg["input_method"])
        ttk.Radiobutton(im_frame, text="Telex (Chuẩn)", variable=self.im_var, value="telex").pack(side=tk.LEFT, padx=8)
        ttk.Radiobutton(im_frame, text="VNI", variable=self.im_var, value="vni").pack(side=tk.LEFT, padx=8)

        # Checkboxes
        self.no_ul_var = tk.BooleanVar(value=self.cfg["no_underline_mode"])
        ttk.Checkbutton(
            main,
            text="Chế độ Không gạch chân (Surrounding Text / Fake Backspace)",
            variable=self.no_ul_var,
        ).pack(anchor=tk.W, pady=3)

        self.restore_var = tk.BooleanVar(value=self.cfg["auto_restore_english"])
        ttk.Checkbutton(
            main,
            text="Tự động khôi phục từ tiếng Anh khi gõ song ngữ (window, software...)",
            variable=self.restore_var,
        ).pack(anchor=tk.W, pady=3)

        self.ortho_var = tk.BooleanVar(value=self.cfg["modern_orthography"])
        ttk.Checkbutton(
            main,
            text="Đặt dấu kiểu mới (hoà, thuý thay vì hòa, thúy)",
            variable=self.ortho_var,
        ).pack(anchor=tk.W, pady=3)

        self.macro_var = tk.BooleanVar(value=self.cfg["enable_macros"])
        ttk.Checkbutton(
            main,
            text="Bật bảng Gõ tắt (Macro)",
            variable=self.macro_var,
        ).pack(anchor=tk.W, pady=3)

        self.quick_var = tk.BooleanVar(value=self.cfg["quick_telex"])
        ttk.Checkbutton(
            main,
            text="Bật Quick Telex (cc=ch, gg=gi, kk=kh, nn=ng, qq=qu, pp=ph, tt=th)",
            variable=self.quick_var,
        ).pack(anchor=tk.W, pady=3)

        # Macro Manager
        ttk.Label(main, text="Danh sách từ Gõ tắt (Macro):", font=("Sans", 11, "bold")).pack(anchor=tk.W, pady=(12, 4))

        tree_frame = ttk.Frame(main)
        tree_frame.pack(fill=tk.BOTH, expand=True)

        self.tree = ttk.Treeview(tree_frame, columns=("key", "val"), show="headings", height=6)
        self.tree.heading("key", text="Từ viết tắt")
        self.tree.heading("val", text="Nội dung thay thế")
        self.tree.column("key", width=130)
        self.tree.column("val", width=340)
        self.tree.pack(side=tk.LEFT, fill=tk.BOTH, expand=True)

        scrollbar = ttk.Scrollbar(tree_frame, orient=tk.VERTICAL, command=self.tree.yview)
        self.tree.configure(yscroll=scrollbar.set)
        scrollbar.pack(side=tk.RIGHT, fill=tk.Y)

        self._refresh_macro_tree()

        add_frame = ttk.Frame(main)
        add_frame.pack(fill=tk.X, pady=8)
        self.new_k = ttk.Entry(add_frame, width=14)
        self.new_k.pack(side=tk.LEFT, padx=(0, 6))
        self.new_v = ttk.Entry(add_frame, width=28)
        self.new_v.pack(side=tk.LEFT, padx=(0, 6))
        ttk.Button(add_frame, text="Thêm / Sửa", command=self.on_add_macro).pack(side=tk.LEFT, padx=4)
        ttk.Button(add_frame, text="Xóa mục chọn", command=self.on_del_macro).pack(side=tk.LEFT, padx=4)

        # Update check (manual; the automatic check runs in the GTK settings app)
        self.auto_update_var = tk.BooleanVar(value=self.cfg.get("auto_check_updates", True))
        ttk.Checkbutton(
            main,
            text="Tự động kiểm tra cập nhật (tối đa một lần mỗi 24 giờ)",
            variable=self.auto_update_var,
        ).pack(anchor=tk.W, pady=3)
        self.update_state = model.load_update_state()
        self.update_label = ttk.Label(main, text=model.format_last_check(self.update_state))
        self.update_label.pack(anchor=tk.W)

        btn_frame = ttk.Frame(main)
        btn_frame.pack(fill=tk.X, pady=(8, 0))
        self.update_btn = ttk.Button(btn_frame, text="Kiểm tra cập nhật", command=self.on_check_update)
        self.update_btn.pack(side=tk.LEFT)
        ttk.Button(btn_frame, text="Lưu cấu hình & Áp dụng", command=self.on_save).pack(side=tk.RIGHT)

    def _refresh_macro_tree(self):
        for item in self.tree.get_children():
            self.tree.delete(item)
        for k, v in sorted(self.cfg["macros"].items()):
            self.tree.insert("", tk.END, values=(k, v))

    def on_add_macro(self):
        k = self.new_k.get().strip()
        v = self.new_v.get().strip()
        err = model.validate_macro_key(k) or model.validate_macro_value(v)
        if err:
            messagebox.showerror("VisKey", err)
            return
        self.cfg["macros"][model.normalize_macro_key(k)] = v
        self.new_k.delete(0, tk.END)
        self.new_v.delete(0, tk.END)
        self._refresh_macro_tree()

    def on_del_macro(self):
        for sel in self.tree.selection():
            vals = self.tree.item(sel, "values")
            if vals:
                self.cfg["macros"].pop(str(vals[0]), None)
        self._refresh_macro_tree()

    def on_check_update(self):
        self.update_btn.state(["disabled"])
        self.update_label.configure(text="Đang kiểm tra cập nhật…")
        box = {}
        state = dict(self.update_state)

        def worker():
            box["done"] = model.run_update_check_guarded(VERSION, state)

        thread = threading.Thread(target=worker, daemon=True)
        thread.start()

        def poll():
            if thread.is_alive():
                self.root.after(200, poll)
                return
            # no result only if the thread died of a BaseException: still re-enable the button
            result, self.update_state = box.get("done") or (
                model.UpdateResult("error", message=model.UPDATE_CHECK_ABORTED), state)
            self.update_btn.state(["!disabled"])
            self.update_label.configure(text=model.format_last_check(self.update_state))
            if result.status == "newer":
                self.update_state["last_notified_version"] = result.version or ""
                try:
                    model.save_update_state(self.update_state)
                except OSError:
                    pass
                if messagebox.askyesno("VisKey", "Đã có VisKey %s (bạn đang dùng %s).\nMở trang tải về?"
                                       % (result.version, VERSION)):
                    webbrowser.open(result.url or model.RELEASES_PAGE_URL)
            elif result.status == "latest":
                messagebox.showinfo("VisKey", "Bạn đang dùng phiên bản mới nhất (%s)." % VERSION)
            else:
                messagebox.showwarning("VisKey", "Không kiểm tra được: %s" % result.message)

        self.root.after(200, poll)

    def on_save(self):
        self.cfg["input_method"] = self.im_var.get()
        self.cfg["no_underline_mode"] = self.no_ul_var.get()
        self.cfg["auto_restore_english"] = self.restore_var.get()
        self.cfg["modern_orthography"] = self.ortho_var.get()
        self.cfg["enable_macros"] = self.macro_var.get()
        self.cfg["quick_telex"] = self.quick_var.get()
        self.cfg["auto_check_updates"] = self.auto_update_var.get()
        try:
            save_config(self.cfg)
        except OSError as e:
            messagebox.showerror("VisKey", "Không lưu được cấu hình: %s" % e)
            return
        messagebox.showinfo("VisKey", "Đã lưu cấu hình VisKey thành công!")


def main() -> int:
    root = tk.Tk()
    VisKeySettingsApp(root)
    root.mainloop()
    return 0


if __name__ == "__main__":
    sys.exit(main())
