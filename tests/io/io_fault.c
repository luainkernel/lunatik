/*
* SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

/*
* /dev/lunatik-io-fault, which fault.sh builds and loads for io to meet what no file system of the
* test host answers: a read that fails and then ends, writes of one byte each, a seek that moves nothing
* and a failed flush.
*/

#include <linux/fs.h>
#include <linux/miscdevice.h>
#include <linux/module.h>
#include <linux/uio.h>

#define FAULT_FIRST	'a'
#define FAULT_SIZE	26

static int fault_open(struct inode *inode, struct file *file)
{
	file->private_data = NULL; /* no read yet */
	return 0;
}

static ssize_t fault_read(struct kiocb *iocb, struct iov_iter *to)
{
	struct file *file = iocb->ki_filp;

	if (file->private_data != NULL)
		return 0;
	file->private_data = file;
	return -EIO;
}

/* takes the letter of its offset, so a write resumed from another byte fails, and past the last nothing */
static ssize_t fault_write(struct kiocb *iocb, struct iov_iter *from)
{
	char byte;

	if (iocb->ki_pos >= FAULT_SIZE)
		return 0;
	if (copy_from_iter(&byte, sizeof(byte), from) != sizeof(byte))
		return -EFAULT;
	if (byte != FAULT_FIRST + iocb->ki_pos)
		return -EBADMSG;
	iocb->ki_pos++;
	return sizeof(byte);
}

static int fault_flush(struct file *file, fl_owner_t id)
{
	return -EDQUOT;
}

static const struct file_operations fault_fops = {
	.owner = THIS_MODULE,
	.open = fault_open,
	.read_iter = fault_read,
	.write_iter = fault_write,
	.llseek = noop_llseek,
	.flush = fault_flush,
};

static struct miscdevice fault_device = {
	.minor = MISC_DYNAMIC_MINOR,
	.name = "lunatik-io-fault",
	.fops = &fault_fops,
	.mode = 0600,
};

module_misc_device(fault_device);
MODULE_LICENSE("Dual MIT/GPL");
MODULE_DESCRIPTION("A device whose reads, writes and flushes fail for the io suite's fault test");

