// SPDX-License-Identifier: GPL-2.0
#include <linux/fs.h>
#include <linux/init.h>
#include <linux/kernel.h>
#include <linux/proc_fs.h>
#include <linux/seq_file.h>
#include <linux/string.h>
#include <asm/setup.h>

enum {
	FLAG_DELETE = 0,
	FLAG_REPLACE,
};

static char new_command_line[COMMAND_LINE_SIZE];

static int cmdline_proc_show(struct seq_file *m, void *v)
{
	seq_puts(m, new_command_line);
	seq_putc(m, '\n');
	return 0;
}

static int cmdline_proc_open(struct inode *inode, struct file *file)
{
	return single_open(file, cmdline_proc_show, NULL);
}

static const struct file_operations cmdline_proc_fops = {
	.open		= cmdline_proc_open,
	.read		= seq_read,
	.llseek		= seq_lseek,
	.release	= single_release,
};

#ifdef CONFIG_PROC_SPOOF_CMDLINE
static int process_flag(int replace, const char *flag, const char *new_var)
{
	char *search = new_command_line;
	char *start_flag, *end_flag;
	size_t flag_len = strlen(flag);
	size_t cmd_len, nvar_len = 0, needed;
	int ret = 0;

	if (!flag_len)
		return 0;

	if (replace) {
		if (!new_var)
			return 0;
		nvar_len = strlen(new_var);
	}

	/* Ensure all instances of a flag are removed */
	while ((start_flag = strstr(search, flag)) != NULL) {
		/* Match only at the beginning of cmdline or after a space */
		if (start_flag != new_command_line && *(start_flag - 1) != ' ') {
			search = start_flag + flag_len;
			continue;
		}

		end_flag = strchr(start_flag, ' ');
		if (end_flag) {
			char *next_flag = end_flag + 1;
			memmove(start_flag, next_flag, strlen(next_flag) + 1);
			ret++;
			search = start_flag;
		} else {
			if (start_flag > new_command_line && *(start_flag - 1) == ' ')
				*(start_flag - 1) = '\0';
			else
				*start_flag = '\0';
			ret++;
			break;
		}
	}

	/* Append replacement once at the end if at least one instance existed */
	if (replace && ret > 0) {
		cmd_len = strlen(new_command_line);
		needed = (cmd_len ? 1 : 0) + flag_len + nvar_len + 1;
		if (cmd_len + needed <= sizeof(new_command_line)) {
			scnprintf(new_command_line + cmd_len,
				  sizeof(new_command_line) - cmd_len,
				  "%s%s%s", cmd_len ? " " : "", flag, new_var);
		}
	}

	return ret;
}
#endif

static int __init proc_cmdline_init(void)
{
	strlcpy(new_command_line, saved_command_line, sizeof(new_command_line));

#ifdef CONFIG_PROC_SPOOF_CMDLINE
	/*
	 * Remove various flags from command line seen by userspace in order to
	 * pass SafetyNet CTS check.
	 */
	process_flag(FLAG_REPLACE, "androidboot.verifiedbootstate=", "green"); // Play Integrity API / SafetyNet
	process_flag(FLAG_REPLACE, "androidboot.warranty_bit=", "0"); // Bootloader status and Knox
	process_flag(FLAG_REPLACE, "androidboot.fmp_config=", "1"); // Samsung Knox FMP / FIPS
#endif

	proc_create("cmdline", 0, NULL, &cmdline_proc_fops);
	return 0;
}
fs_initcall(proc_cmdline_init);
