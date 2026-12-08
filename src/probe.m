#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <IOUSBHost/IOUSBHost.h>
#include <libkern/OSByteOrder.h>

static unsigned LE16(const uint8_t *p) {
    return p[0] | ((unsigned)p[1] << 8);
}

static uint32_t LE32(const uint8_t *p) {
    return LE16(p) | ((uint32_t)LE16(p + 2) << 16);
}

static NSDictionary *ParseChipReply(NSData *data) {
    const uint8_t *b = data.bytes;
    if (data.length < 24 || LE16(b) < 20 || LE16(b) > data.length - 4 ||
        (b[2] & 0x7f) != 0x11 || LE16(b + 4) != 0x0401 ||
        LE16(b + 6) != 100 || LE16(b + 8) != 1 || LE16(b + 10) != 8 ||
        LE32(b + 16) != 0x40500000) return nil;
    uint32_t value = LE32(b + 20);
    unsigned revision = (value >> 16) & 0xff;
    NSString *name = revision == 1 ? @"U01" : revision == 3 ? @"U02" :
                     revision == 7 ? @"U03" : @"unknown";
    return @{@"register_address": @"0x40500000",
             @"register_value": [NSString stringWithFormat:@"0x%08x", value],
             @"revision_code": @(revision), @"revision": name};
}

static NSDictionary *ParseConfiguration(NSData *data) {
    const uint8_t *b = data.bytes;
    NSUInteger size = data.length;
    if (size < 9 || b[0] != 9 || b[1] != 2 || LE16(b + 2) != size)
        return nil;
    NSMutableArray *interfaces = [NSMutableArray array];
    NSMutableDictionary *current = nil;
    for (NSUInteger offset = 9; offset < size;) {
        if (size - offset < 2) return nil;
        const uint8_t *d = b + offset;
        if (d[0] < 2 || d[0] > size - offset) return nil;
        if (d[1] == 4) {
            if (d[0] < 9) return nil;
            current = [@{@"number": @(d[2]), @"alternate": @(d[3]),
                         @"class": @(d[5]), @"subclass": @(d[6]),
                         @"protocol": @(d[7]), @"expected_endpoints": @(d[4]),
                         @"endpoints": [NSMutableArray array]} mutableCopy];
            [interfaces addObject:current];
        } else if (d[1] == 5) {
            if (d[0] < 7 || !current) return nil;
            [current[@"endpoints"] addObject:@{
                @"address": @(d[2]), @"direction": (d[2] & 0x80) ? @"in" : @"out",
                @"transfer_type": @(d[3] & 3), @"max_packet_size": @(LE16(d + 4))}];
        }
        offset += d[0];
    }
    NSMutableSet *numbers = [NSMutableSet set];
    for (NSDictionary *interface in interfaces) {
        if ([interface[@"endpoints"] count] != [interface[@"expected_endpoints"] unsignedIntegerValue])
            return nil;
        [numbers addObject:interface[@"number"]];
    }
    if (numbers.count != b[4]) return nil;
    return @{@"value": @(b[5]), @"interfaces": interfaces};
}

static NSDictionary *Properties(io_registry_entry_t entry) {
    CFMutableDictionaryRef result = NULL;
    if (IORegistryEntryCreateCFProperties(entry, &result, kCFAllocatorDefault, 0) != KERN_SUCCESS)
        return @{};
    return CFBridgingRelease(result);
}

static NSString *HexData(NSData *data) {
    NSMutableString *result = [NSMutableString string];
    const uint8_t *bytes = data.bytes;
    for (NSUInteger i = 0; i < data.length; i++) [result appendFormat:@"%02x", bytes[i]];
    return result;
}

static void RecordError(NSMutableDictionary *result, NSString *stage, NSError *error) {
    result[@"error"] = @{@"stage": stage, @"domain": error.domain ?: @"probe",
                         @"code": @(error.code), @"message": error.localizedDescription ?: @"Invalid response"};
}

static NSData *GetConfiguration(IOUSBHostDevice *device, NSUInteger length, NSError **error) {
    NSMutableData *data = [NSMutableData dataWithLength:length];
    IOUSBDeviceRequest request = {.bmRequestType = 0x80, .bRequest = 6,
        .wValue = OSSwapHostToLittleInt16(0x0200), .wIndex = 0,
        .wLength = OSSwapHostToLittleInt16((uint16_t)length)};
    NSUInteger transferred = 0;
    if (![device sendDeviceRequest:request data:data bytesTransferred:&transferred
                completionTimeout:2 error:error]) return nil;
    if (transferred > length) return nil;
    data.length = transferred;
    return data;
}

static BOOL ReadDescriptors(io_service_t service, NSMutableDictionary *result) {
    NSError *error = nil;
    // No capture, seize, reset, configuration change, firmware upload or vendor writes.
    IOUSBHostDevice *device = [[IOUSBHostDevice alloc] initWithIOService:service
        options:IOUSBHostObjectInitOptionsNone queue:nil error:&error interestHandler:nil];
    if (!device) {
        RecordError(result, @"open_device", error);
        return NO;
    }
    @try {
        NSData *header = GetConfiguration(device, 9, &error);
        if (header.length != 9) {
            RecordError(result, @"read_configuration_header", error);
            return NO;
        }
        const uint8_t *bytes = header.bytes;
        NSUInteger length = LE16(bytes + 2);
        if (bytes[0] != 9 || bytes[1] != 2 || length < 9 || length > 4096) {
            RecordError(result, @"validate_configuration_header", nil);
            return NO;
        }
        NSData *data = GetConfiguration(device, length, &error);
        NSDictionary *configuration = data ? ParseConfiguration(data) : nil;
        if (!configuration) {
            RecordError(result, @"read_configuration", error);
            return NO;
        }
        result[@"configuration"] = configuration;
        result[@"configuration_hex"] = HexData(data);
        return YES;
    } @finally {
        [device destroy];
    }
}

static BOOL ReadChip(io_service_t service, NSMutableDictionary *result) {
    NSArray *interfaces = result[@"configuration"][@"interfaces"];
    NSDictionary *descriptor = [interfaces firstObject];
    NSArray *endpoints = descriptor[@"endpoints"];
    if (![result[@"product_id"] isEqual:@"8d80"] || interfaces.count != 1 ||
        [descriptor[@"number"] unsignedIntValue] != 0 ||
        [descriptor[@"alternate"] unsignedIntValue] != 0 ||
        [descriptor[@"class"] unsignedIntValue] != 255 || endpoints.count != 2) {
        RecordError(result, @"unsupported_chip_read_interface", nil);
        return NO;
    }
    NSMutableSet *addresses = [NSMutableSet set];
    for (NSDictionary *ep in endpoints) {
        if ([ep[@"transfer_type"] unsignedIntValue] != 2) return NO;
        [addresses addObject:ep[@"address"]];
    }
    if (![addresses isEqualToSet:[NSSet setWithArray:@[@1, @130]]]) return NO;

    io_iterator_t iterator = IO_OBJECT_NULL;
    if (IORegistryEntryCreateIterator(service, kIOServicePlane, kIORegistryIterateRecursively,
                                      &iterator) != KERN_SUCCESS) return NO;
    NSError *error = nil;
    IOUSBHostInterface *interface = nil;
    io_service_t child;
    while ((child = IOIteratorNext(iterator))) {
        if (IOObjectConformsTo(child, "IOUSBHostInterface")) {
            NSDictionary *p = Properties(child);
            if ([p[@"bInterfaceNumber"] isEqual:@0] && [p[@"bInterfaceClass"] isEqual:@255]) {
                interface = [[IOUSBHostInterface alloc] initWithIOService:child
                    options:IOUSBHostObjectInitOptionsNone queue:nil error:&error interestHandler:nil];
                IOObjectRelease(child);
                break;
            }
        }
        IOObjectRelease(child);
    }
    IOObjectRelease(iterator);
    if (!interface) { RecordError(result, @"open_interface", error); return NO; }
    @try {
        IOUSBHostPipe *out = [interface copyPipeWithAddress:1 error:&error];
        IOUSBHostPipe *in = [interface copyPipeWithAddress:130 error:&error];
        if (!out || !in) { RecordError(result, @"open_bulk_pipes", error); return NO; }
        // Only DBG_MEM_READ_REQ for the vendor-documented chip-ID address is implemented.
        const uint8_t request[] = {0x10,0,0x11,0, 0,0,0,0, 0,4,1,0,100,0,4,0, 0,0,0x50,0x40};
        NSMutableData *tx = [NSMutableData dataWithBytes:request length:sizeof(request)];
        NSUInteger transferred = 0;
        if (![out sendIORequestWithData:tx bytesTransferred:&transferred completionTimeout:2 error:&error] ||
            transferred != sizeof(request)) {
            RecordError(result, @"send_chip_read_request", error); return NO;
        }
        NSMutableData *rx = [NSMutableData dataWithLength:2048];
        transferred = 0;
        if (![in sendIORequestWithData:rx bytesTransferred:&transferred completionTimeout:2 error:&error] ||
            transferred > rx.length) {
            RecordError(result, @"receive_chip_read_reply", error); return NO;
        }
        rx.length = transferred;
        result[@"chip_reply_hex"] = HexData(rx);
        NSDictionary *chip = ParseChipReply(rx);
        if (!chip) { RecordError(result, @"validate_chip_read_reply", nil); return NO; }
        result[@"chip"] = chip;
        return YES;
    } @finally {
        [interface destroy];
    }
}

static int SelfTest(void) {
    uint8_t valid[] = {9,2,32,0,1,1,0,0x80,50, 9,4,0,0,2,255,255,255,0,
                      7,5,0x81,2,0,2,0, 7,5,0x02,2,0,2,0};
    NSData *data = [NSData dataWithBytes:valid length:sizeof(valid)];
    NSDictionary *parsed = ParseConfiguration(data);
    NSArray *interfaces = parsed[@"interfaces"];
    NSArray *endpoints = [interfaces firstObject][@"endpoints"];
    if (!parsed || endpoints.count != 2 || ![endpoints[0][@"address"] isEqual:@129]) return 1;
    if (ParseConfiguration([data subdataWithRange:NSMakeRange(0, 8)])) return 1;
    if (ParseConfiguration([data subdataWithRange:NSMakeRange(0, 31)])) return 1;
    uint8_t invalid[sizeof(valid)];
    memcpy(invalid, valid, sizeof(valid)); invalid[9] = 0;
    if (ParseConfiguration([NSData dataWithBytes:invalid length:sizeof(invalid)])) return 1;
    memcpy(invalid, valid, sizeof(valid)); invalid[18] = 255;
    if (ParseConfiguration([NSData dataWithBytes:invalid length:sizeof(invalid)])) return 1;
    memcpy(invalid, valid, sizeof(valid)); invalid[13] = 3;
    if (ParseConfiguration([NSData dataWithBytes:invalid length:sizeof(invalid)])) return 1;
    memcpy(invalid, valid, sizeof(valid)); invalid[4] = 2;
    if (ParseConfiguration([NSData dataWithBytes:invalid length:sizeof(invalid)])) return 1;
    uint8_t reply[] = {20,0,0x11,0, 1,4,100,0,1,0,8,0, 0,0,0,0, 0,0,0x50,0x40, 0,0,3,0};
    NSData *replyData = [NSData dataWithBytes:reply length:sizeof(reply)];
    if (![ParseChipReply(replyData)[@"revision"] isEqual:@"U02"]) return 1;
    if (ParseChipReply([replyData subdataWithRange:NSMakeRange(0, 23)])) return 1;
    reply[4] = 3;
    if (ParseChipReply([NSData dataWithBytes:reply length:sizeof(reply)])) return 1;
    reply[4] = 1; reply[16] = 1;
    if (ParseChipReply([NSData dataWithBytes:reply length:sizeof(reply)])) return 1;
    puts("PASS: 11 USB descriptor/chip reply parser checks (no hardware access)");
    return 0;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1], "--self-test")) return SelfTest();
        BOOL chipInfo = argc == 2 && !strcmp(argv[1], "--chip-info");
        BOOL descriptors = chipInfo || (argc == 2 && !strcmp(argv[1], "--descriptors"));
        if (argc > 1 && !descriptors) {
            fprintf(stderr, "Usage: ax900-probe [--descriptors | --chip-info | --self-test]\n");
            return 64;
        }
        io_iterator_t iterator = IO_OBJECT_NULL;
        if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"),
                                         &iterator) != KERN_SUCCESS) return 1;
        NSMutableArray *devices = [NSMutableArray array];
        int status = 0;
        io_service_t service;
        while ((service = IOIteratorNext(iterator))) {
            NSDictionary *p = Properties(service);
            unsigned vendor = [p[@"idVendor"] unsignedIntValue];
            unsigned product = [p[@"idProduct"] unsignedIntValue];
            if (vendor == 0xa69c && (product == 0x5723 || product == 0x8d80)) {
                NSMutableDictionary *item = [@{
                    @"vendor_id": [NSString stringWithFormat:@"%04x", vendor],
                    @"product_id": [NSString stringWithFormat:@"%04x", product],
                    @"name": p[@"USB Product Name"] ?: @"",
                    @"location_id": p[@"locationID"] ?: @0,
                    @"mode": product == 0x5723 ? @"installer_storage" : @"d80_pre_firmware_usb"
                } mutableCopy];
                if (descriptors && !ReadDescriptors(service, item)) status = 1;
                else if (chipInfo && !ReadChip(service, item)) status = 1;
                [devices addObject:item];
            }
            IOObjectRelease(service);
        }
        IOObjectRelease(iterator);
        if (!devices.count) status = 2;
        NSDictionary *report = @{@"schema": @1, @"devices": devices,
            @"hotspot_implemented": @NO, @"firmware_loaded_by_probe": @NO,
            @"operation": chipInfo ? @"read_chip_id" : descriptors ? @"read_usb_descriptors" : @"registry_only"};
        NSError *error = nil;
        NSData *json = [NSJSONSerialization dataWithJSONObject:report
            options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:&error];
        if (!json) { fprintf(stderr, "%s\n", error.localizedDescription.UTF8String); return 1; }
        fwrite(json.bytes, 1, json.length, stdout);
        puts("");
        return status;
    }
}
