/*
* SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

/*
* A HID transport, which hardirq.sh and tests/crypto/irqsoff.sh build and load: it adds one device and, as it
* loads, hands it <reports> input reports as an HCD without HCD_BH, OHCI's, completes its URBs, and no test
* host carries such a controller. They come from hardirq context, or, with threaded=1, as in the thread a
* kernel booted with threadirqs runs that HCD's handler in, on a task with bottom halves and IRQs off.
*/

#include <linux/hid.h>
#include <linux/irq_work.h>
#include <linux/module.h>

#define TRANSPORT_VENDOR	0xf055
#define TRANSPORT_PRODUCT	0x2379

static u8 transport_rdesc[] = {
	0x06, 0x00, 0xff,	/* Usage Page (Vendor Defined 0xff00) */
	0x09, 0x01,		/* Usage (0x01) */
	0xa1, 0x01,		/* Collection (Application) */
	0x09, 0x02,		/* Usage (0x02) */
	0x15, 0x00,		/* Logical Minimum (0) */
	0x26, 0xff, 0x00,	/* Logical Maximum (255) */
	0x75, 0x08,		/* Report Size (8) */
	0x95, 0x02,		/* Report Count (2) */
	0x81, 0x02,		/* Input (Data, Variable, Absolute) */
	0xc0,			/* End Collection */
};

static u8 transport_report[2];
static struct hid_device *transport_hdev;

static int status;
module_param(status, int, 0444);
MODULE_PARM_DESC(status, "what hid_input_report returned for the last report");

static unsigned int reports = 1;
module_param(reports, uint, 0444);
MODULE_PARM_DESC(reports, "how many reports the device gets");

static bool threaded;
module_param(threaded, bool, 0444);
MODULE_PARM_DESC(threaded, "deliver as a forced interrupt thread does, not from hardirq context");

/* as usbhid's hid_irq_in hands each completed URB on */
static void transport_deliver(struct irq_work *work)
{
	for (unsigned int i = 0; i < reports; i++)
		status = hid_input_report(transport_hdev, HID_INPUT_REPORT, transport_report,
			sizeof(transport_report), 1);
}

static struct irq_work transport_work = IRQ_WORK_INIT_HARD(transport_deliver);

/* based on irq_forced_thread_fn() @ kernel/irq/manage.c, without PREEMPT_RT */
static void transport_thread(void)
{
	local_bh_disable();
	local_irq_disable();
	transport_deliver(&transport_work);
	local_irq_enable();
	local_bh_enable();
}

static int transport_parse(struct hid_device *hdev)
{
	return hid_parse_report(hdev, transport_rdesc, sizeof(transport_rdesc));
}

/* nothing to start or open: the reports come as the module loads */
static int transport_open(struct hid_device *hdev)
{
	return 0;
}

static void transport_close(struct hid_device *hdev)
{
}

static int transport_raw_request(struct hid_device *hdev, unsigned char reportnum, __u8 *buf, size_t len,
	unsigned char rtype, int reqtype)
{
	return -EIO;
}

static const struct hid_ll_driver transport_driver = {
	.start = transport_open,
	.stop = transport_close,
	.open = transport_open,
	.close = transport_close,
	.parse = transport_parse,
	.raw_request = transport_raw_request,
};

static int __init transport_init(void)
{
	int ret;

	transport_hdev = hid_allocate_device();
	if (IS_ERR(transport_hdev))
		return PTR_ERR(transport_hdev);

	transport_hdev->ll_driver = &transport_driver;
	transport_hdev->bus = BUS_VIRTUAL;
	transport_hdev->vendor = TRANSPORT_VENDOR;
	transport_hdev->product = TRANSPORT_PRODUCT;
	strscpy(transport_hdev->name, "lunatik-transport", sizeof(transport_hdev->name));

	/* binds a driver that asks for no asynchronous probe before it returns */
	if ((ret = hid_add_device(transport_hdev)) != 0) {
		hid_destroy_device(transport_hdev);
		return ret;
	}

	if (threaded)
		transport_thread();
	else {
		irq_work_queue(&transport_work);
		irq_work_sync(&transport_work);
	}
	return 0;
}

static void __exit transport_exit(void)
{
	hid_destroy_device(transport_hdev);
}

module_init(transport_init);
module_exit(transport_exit);
MODULE_LICENSE("Dual MIT/GPL");
MODULE_DESCRIPTION("A HID transport whose reports come with IRQs off, for the hid and crypto suites");

