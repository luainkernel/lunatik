/*
* SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

/*
* The devices fault.sh builds and loads for io to meet what no file system of the test host answers:
* /dev/lunatik-io-fault, a read that fails and then ends, writes of one byte each, a seek that moves
* nothing and a failed flush; and two that hand the alphabet to every read, whatever its offset, and
* swallow every write, /dev/lunatik-io-positionless, whose seek succeeds and whose reads move no position,
* as a CUSE device's, and /dev/lunatik-io-unseekable, whose reads move the position, as a tap device's.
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

static const char letters[] = "abcdefghijklmnopqrstuvwxyz";

static ssize_t positionless_read(struct kiocb *iocb, struct iov_iter *to)
{
	return copy_to_iter(letters, FAULT_SIZE, to);
}

static ssize_t unseekable_read(struct kiocb *iocb, struct iov_iter *to)
{
	return iocb->ki_pos = copy_to_iter(letters, FAULT_SIZE, to);
}

static ssize_t swallow_write(struct kiocb *iocb, struct iov_iter *from)
{
	return iov_iter_count(from);
}

static const struct file_operations positionless_fops = {
	.owner = THIS_MODULE,
	.read_iter = positionless_read,
	.write_iter = swallow_write,
	.llseek = noop_llseek,
};

static const struct file_operations unseekable_fops = {
	.owner = THIS_MODULE,
	.read_iter = unseekable_read,
	.write_iter = swallow_write,
};

#define FAULT_DEVICE(n, f)	{.minor = MISC_DYNAMIC_MINOR, .name = "lunatik-io-" n, .fops = (f), .mode = 0600}

static struct miscdevice fault_devices[] = {
	FAULT_DEVICE("fault", &fault_fops),
	FAULT_DEVICE("positionless", &positionless_fops),
	FAULT_DEVICE("unseekable", &unseekable_fops),
};

static void fault_deregister(int n)
{
	while (n--)
		misc_deregister(&fault_devices[n]);
}

static int __init fault_init(void)
{
	for (int i = 0; i < ARRAY_SIZE(fault_devices); i++) {
		int ret = misc_register(&fault_devices[i]);

		if (ret) {
			fault_deregister(i);
			return ret;
		}
	}
	return 0;
}

static void __exit fault_exit(void)
{
	fault_deregister(ARRAY_SIZE(fault_devices));
}

module_init(fault_init);
module_exit(fault_exit);
MODULE_LICENSE("Dual MIT/GPL");
MODULE_DESCRIPTION("Devices that fail, or keep no position, for the io suite's fault test");

