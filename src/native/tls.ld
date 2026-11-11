SECTIONS {
  .morpfer_sdk_tls (NOLOAD) : { KEEP(*(.morpfer_sdk_tls)) }
}
INSERT AFTER .tbss;
