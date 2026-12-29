/* The verifier finds the queue by ELF section, independent of its address. */
INCLUDE memory.x
REGION_ALIAS("REGION_MAILBOX", RAM);
INCLUDE mailbox.x
