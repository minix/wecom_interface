const std = @import("std");
const Io = std.Io;
const log = std.log.scoped(.@"examples/form");
const json = std.json;
const Writer = std.Io.Writer;

const zzz = @import("zzz");
const http = zzz.HTTP;
const Server = http.Server;
const Router = http.Router;
const Context = http.Context;
const Route = http.Route;
const Form = http.Form;
const Query = http.Query;
const Respond = http.Respond;
const Date = http.Date;

const Key = struct {
    key: []const u8,
};

const Payload = struct {
    msgtype: []const u8 = "markdown",
    markdown: struct {
        content: []const u8,
    },
};

const Alerts = struct {
    receiver: []const u8,
    status: []const u8,
    alerts: []struct {
        status: []const u8,
        labels: struct {
            alertname: []const u8,
            severity: []const u8,
            node: ?[]const u8 = null,
            instance: ?[]const u8 = null,
            team: []const u8,
        },
        annotations: struct {
            description: []const u8,
            summary: []const u8,
        },
        startsAt: []const u8,
        endsAt: []const u8,
    },
};

const Client = std.http.Client;
const wc_url: []const u8 = "https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=";

fn send_handler(allocator: std.mem.Allocator, io: std.Io, wcurl: []const u8, body: []const u8) !void {
    const wx_body = Payload { 
        .markdown = .{
            .content = body,
        },
    };

    var buffer: [0x10240]u8 = undefined;
    var fixed_writer: Writer = .fixed(&buffer);
    var jw: json.Stringify = .{ .writer = &fixed_writer, .options = .{ .whitespace = .indent_1 } };
    try jw.write(wx_body);
    
    var client: Client = .{
        .allocator = allocator,
        .io = io,
    };
    
    defer client.deinit();
    var result_body = std.Io.Writer.Allocating.init(allocator);
    defer result_body.deinit();
    const payload: []const u8 = fixed_writer.buffered();

    const opts: Client.FetchOptions = .{
        .method = .POST,
        .location = .{ .url = wcurl, },
        .headers = .{ .content_type = .{ .override = "application/json" }, },
        .response_writer = &result_body.writer,
        .payload = payload,
    };
    _ = try client.fetch(opts);
}

// Usage: curl -XPOST -d "hahahah" "http://localhost:9862/deploy?key=wecom-key"
fn deploy_hint_handler(ctx: *const Context, _: void) !Respond {
    const wecom = switch (ctx.request.method.?) {
        .GET, .POST => try Query(Key).parse(ctx.allocator, ctx),
        else => return error.UnexpectedMethod,
    };
    
    const bj_time: i64 = 8 * 3600;
    const ts = std.Io.Clock.real.now(ctx.io).toSeconds();
    var date: Date = Date.init(ts + bj_time);
    var buffer = [_]u8{0} ** 49;
    const http_date = date.to_http_date();
    const now_str = try http_date.into_buf(buffer[0..]);
    
    const request_body: []const u8 = ctx.request.body orelse "none";

    const content = try std.fmt.allocPrint(
        ctx.allocator,
        "## 提醒\n>**详情: <font color=\"warning\">{s}</font>\n>**时间: {s}\n",
        .{request_body, now_str, },
    );
    defer ctx.allocator.free(content);

    const wxurl: []const u8 = try std.mem.concat(ctx.allocator, u8, &[_][]const u8{ wc_url, wecom.key });
        
    try send_handler(ctx.allocator, ctx.io, wxurl, content);
    
    return ctx.response.apply(.{
        .status = .OK,
        .mime = http.Mime.TEXT,
        .body = "haha",
    });     
}

// Usage: http://localhost:9862/warning?key=wecom-key
// Add require body and header Content-Type: application/json
fn warning_handler(ctx: *const Context, _: void) !Respond {
    const wecom = switch (ctx.request.method.?) {
        .POST => try Query(Key).parse(ctx.allocator, ctx),
        else => return error.UnexpectedMethod,
    };

    const json_body = ctx.request.body orelse "";
    const parsed_json = json.parseFromSlice(Alerts, ctx.allocator, json_body,  .{ .ignore_unknown_fields = true }) catch |e| {
        return e;
    };
    defer parsed_json.deinit();
        
    const alerts = parsed_json.value.alerts;
    for (alerts) |alert| {
        var alert_info = std.mem.splitSequence(u8, alert.annotations.description, "\n ");
        const desc_str = alert_info.first();
        const value_str = alert_info.next() orelse {
            log.err("Description format error: missing second line", .{});
            continue;
        };
        var get_alert_value = std.mem.splitSequence(u8, value_str, " = ");
        _ = get_alert_value.first();
        const alert_value_raw = get_alert_value.next() orelse "N/A";
        const alert_value = std.mem.trim(u8, alert_value_raw, " ");
        
        const content = try std.fmt.allocPrint(
            ctx.allocator,
            "事态: {s}\n告警事项: {s}\n情况: <font color=\"warning\">{s}</font>\n说明: {s}\n实例: {s}\n告警值: {s}\n告警时间: {s}\n",
            .{
                alert.status, 
                alert.labels.alertname, 
                alert.labels.severity, 
                desc_str, 
                alert.labels.node orelse "找不到节点", 
                alert_value, alert.startsAt
                },
        );
        defer ctx.allocator.free(content);
        const wxurl: []const u8 = try std.mem.concat(ctx.allocator, u8, &[_][]const u8{ wc_url, wecom.key });
        try send_handler(ctx.allocator, ctx.io, wxurl, content);
    }
    
    return ctx.response.apply(.{
        .status = .OK,
        .mime = http.Mime.TEXT,
        .body = "haha",
    });    
}

pub fn main(init: std.process.Init.Minimal) !void {
    const host: []const u8 = "0.0.0.0";
    const port: u16 = 9860;

    var gpa: std.heap.DebugAllocator(.{}) = .init;
    const allocator = gpa.allocator();
    defer _ = gpa.deinit();

    var threaded: std.Io.Threaded = .init(allocator, .{ .environ = init.environ });
    defer threaded.deinit();
    const io = threaded.io();

    var router = try Router.init(allocator, &.{
        Route.init("/deploy").get({}, deploy_hint_handler).post({}, deploy_hint_handler).layer(),
        Route.init("/warning").post({}, warning_handler).layer(),
    }, .{});
    defer router.deinit(allocator);

    const addr = try Io.net.IpAddress.parse(host, port);
    var s = try addr.listen(io, .{});
    defer s.deinit(io);

    var server = try Server.init(allocator, io, .{
        .socket_buffer_bytes = 4096 * 8,
        .keepalive_count_max = null,
        .connection_count_max = 1024,
    });
    defer server.deinit();
    try server.serve(&router, &s);
}
