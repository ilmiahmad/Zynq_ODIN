// SPDX-License-Identifier: GPL-2.0
#include <linux/dma-mapping.h>
#include <linux/iopoll.h>
#include <linux/miscdevice.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/uaccess.h>
#include <linux/version.h>
#include "odin.h"

/* One KV260 accelerator. Serialize removal, ownership and command submission. */
static DEFINE_MUTEX(lock);
static struct file *owner;
static void __iomem *regs;
static dma_addr_t bus;
static u32 *buffer;
static bool online;

static int odin_open(struct inode *inode, struct file *file)
{
    int ret = 0;

    mutex_lock(&lock);
    if (!online || owner || (readl(regs + DMA_STATUS) & 1)) {
        ret = -EBUSY;
    } else {
        owner = file;
        writel(1, regs + RESET);
        writel(7, regs + ERRORS);
        writel(0, regs + RESET);
    }
    mutex_unlock(&lock);
    return ret;
}

static int odin_release(struct inode *inode, struct file *file)
{
    mutex_lock(&lock);
    owner = NULL;
    mutex_unlock(&lock);
    return 0;
}

static long submit(struct odin_job *job)
{
    u32 status, words;
    int ret;

    if (readl(regs + DMA_STATUS) & 1)
        return -EBUSY;
    switch (job->op) {
    case LOAD_NEURONS: words = 256; break;
    case LOAD_SYNAPSES: words = ODIN_WORDS; break;
    case SAVE_NEURONS: words = 0; break;
    case RUN_BATCH:
        if (!job->count || job->count > ODIN_WORDS)
            return -EINVAL;
        words = job->count;
        break;
    default: return -EINVAL;
    }
    if (job->count != words || (job->config & ~0xff01u))
        return -EINVAL;
    if (words && copy_from_user(buffer, u64_to_user_ptr(job->input), words * 4))
        return -EFAULT;
    dma_wmb();
    writel(job->config, regs + CONFIG);
    writel(lower_32_bits(bus), regs + DMA_BASE);
    writel(words, regs + DMA_COUNT);
    writel(job->op, regs + DMA_CMD);
    ret = readl_poll_timeout(regs + DMA_STATUS, status, !(status & 1), 10, 2000000);
    if (ret)
        return ret;
    if (status != 2 || readl(regs + ERRORS))
        return -EIO;
    job->produced = readl(regs + DMA_RESULT);
    if (job->produced > ODIN_WORDS)
        return -EIO;
    dma_rmb();
    if (job->produced && copy_to_user(u64_to_user_ptr(job->output),
                                     buffer + ODIN_WORDS, job->produced * 4))
        return -EFAULT;
    return 0;
}

static long odin_ioctl(struct file *file, unsigned int cmd, unsigned long arg)
{
    struct odin_job job;
    void __user *ptr = (void __user *)arg;
    long ret;

    if (cmd != ODIN_SUBMIT)
        return -ENOTTY;
    if (copy_from_user(&job, ptr, sizeof(job)))
        return -EFAULT;
    mutex_lock(&lock);
    ret = online && file == owner ? submit(&job) : -ENODEV;
    mutex_unlock(&lock);
    if (!ret && copy_to_user(ptr, &job, sizeof(job)))
        return -EFAULT;
    return ret;
}

static const struct file_operations ops = {
    .owner = THIS_MODULE, .open = odin_open, .release = odin_release,
    .unlocked_ioctl = odin_ioctl,
};
static struct miscdevice node = {
    .minor = MISC_DYNAMIC_MINOR, .name = "odin", .fops = &ops, .mode = 0600,
};

static int odin_probe(struct platform_device *pdev)
{
    struct device *dev = &pdev->dev;
    int ret;

    mutex_lock(&lock);
    if (online || owner) {
        mutex_unlock(&lock);
        return -EBUSY;
    }
    regs = devm_platform_ioremap_resource(pdev, 0);
    if (IS_ERR(regs)) { ret = PTR_ERR(regs); goto out; }
    if (readl(regs + ID) != ODIN_ID) { ret = -ENODEV; goto out; }
    ret = dma_set_mask_and_coherent(dev, DMA_BIT_MASK(32));
    if (ret) goto out;
    buffer = dma_alloc_coherent(dev, ODIN_SIZE, &bus, GFP_KERNEL);
    if (!buffer) { ret = -ENOMEM; goto out; }
    /* HP0 maps only DDR_LOW, even when Linux requires a 32-bit DMA mask. */
    if (bus > 0x80000000ULL - ODIN_SIZE || !IS_ALIGNED(bus, 16)) {
        dev_err(dev, "DMA allocation outside aligned DDR_LOW window: %pad\n", &bus);
        dma_free_coherent(dev, ODIN_SIZE, buffer, bus);
        ret = -ERANGE;
        goto out;
    }
    ret = misc_register(&node);
    if (ret) dma_free_coherent(dev, ODIN_SIZE, buffer, bus);
    else online = true;
out:
    mutex_unlock(&lock);
    return ret;
}

#if LINUX_VERSION_CODE < KERNEL_VERSION(6, 11, 0)
static int odin_remove(struct platform_device *pdev)
#else
static void odin_remove(struct platform_device *pdev)
#endif
{
    u32 status;

    misc_deregister(&node);
    mutex_lock(&lock);
    online = false;
    /* Never recycle pages still reachable by an outstanding AXI transfer. */
    if (readl_poll_timeout(regs + DMA_STATUS, status, !(status & 1), 10, 2000000))
        dev_err(&pdev->dev, "DMA still active: retaining allocation; reboot required\n");
    else
        dma_free_coherent(&pdev->dev, ODIN_SIZE, buffer, bus);
    mutex_unlock(&lock);
#if LINUX_VERSION_CODE < KERNEL_VERSION(6, 11, 0)
    return 0;
#endif
}

static const struct of_device_id matches[] = { { .compatible = "tinyodin,kv260-v3" }, {} };
MODULE_DEVICE_TABLE(of, matches);
static struct platform_driver odin_driver = {
    .probe = odin_probe, .remove = odin_remove,
    .driver = { .name = "odin", .of_match_table = matches },
};
module_platform_driver(odin_driver);
MODULE_LICENSE("GPL");
