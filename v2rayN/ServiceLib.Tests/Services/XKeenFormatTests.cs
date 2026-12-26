using Assert = Xunit.Assert;

namespace ServiceLib.Tests.Services;

public class XKeenFormatTests
{
    [Test]
    public void MissingParamsKeepsLegacyFormat()
    {
        var parsed = XKeenExportService.Parse(["[set.1]", "content = demo(edge)"]);
        Assert.False(parsed.NewFormat);
        Assert.Empty(parsed.Errors);
    }

    [Test]
    [Arguments("0", false)]
    [Arguments("1", true)]
    public void ParamsSelectsFormatWithoutChangingSets(string value, bool expected)
    {
        var parsed = XKeenExportService.Parse(
            ["[Params]", $"new_format = {value}", "[set.1]", "content = demo(edge, backup), spx=\"\""]);
        Assert.Equal(expected, parsed.NewFormat);
        Assert.Empty(parsed.Errors);
        var set = Assert.Single(parsed.Sets);
        Assert.Equal(["edge", "backup"], set.Servers.Select(server => server.ServerPrefix));
        Assert.All(set.Servers, server => Assert.Equal(string.Empty, server.SpiderXOverride));
    }

    [Test]
    public void ParamsCanFollowASetAndUsesCaseInsensitiveNames()
    {
        var parsed = XKeenExportService.Parse(
            ["[set.1]", "content = first(edge)", "[pArAmS]", "NEW_FORMAT=1",
             "[set.2]", "content = second(backup)"]);
        Assert.True(parsed.NewFormat);
        Assert.Empty(parsed.Errors);
        Assert.Equal(["set.1", "set.2"], parsed.Sets.Select(set => set.Name));
    }

    [Test]
    public void MissingFormatInParamsDefaultsToLegacy()
    {
        var parsed = XKeenExportService.Parse(["[Params]", "[set.1]", "content = demo(edge)"]);
        Assert.False(parsed.NewFormat);
        Assert.Empty(parsed.Errors);
    }

    [Test]
    [Arguments("2")]
    [Arguments("true")]
    public void InvalidFormatIsReportedAndDoesNotEnableNewFormat(string value)
    {
        var parsed = XKeenExportService.Parse(
            ["[Params]", $"new_format={value}", "[set.1]", "content = demo(edge)"]);
        Assert.False(parsed.NewFormat);
        Assert.Single(parsed.Errors);
        Assert.Single(parsed.Sets);
    }

    [Test]
    public void FlatGeneratorOutputBecomesTheLegacyRouterShapeByDefault()
    {
        var source = FlatVless();
        var unchanged = source.DeepClone();
        var result = XKeenExportService.NormalizeOutboundsForXKeen(source);
        var expected = JsonNode.Parse("""
        {
          "outbounds": [
            {
              "tag": "vless-reality", "protocol": "vless",
              "settings": {
                "vnext": [{
                  "address": "edge.example.test", "port": 443,
                  "users": [{
                    "id": "00000000-0000-0000-0000-000000000001",
                    "encryption": "none", "flow": "xtls-rprx-vision", "level": 0
                  }]
                }]
              },
              "streamSettings": {
                "network": "tcp", "security": "reality",
                "realitySettings": {
                  "serverName": "www.example.test", "fingerprint": "chrome",
                  "publicKey": "test-public-key", "shortId": "00", "spiderX": "/profile"
                }
              }
            },
            { "tag": "direct", "protocol": "freedom" },
            { "tag": "block", "protocol": "blackhole", "settings": { "response": { "type": "http" } } }
          ]
        }
        """)!;
        Assert.True(JsonNode.DeepEquals(expected, result));
        Assert.True(JsonNode.DeepEquals(unchanged, source));
    }

    [Test]
    public void NewFormatKeepsFlatSettingsAndRealityParameters()
    {
        var source = FlatVless();
        var result = XKeenExportService.NormalizeOutboundsForXKeen(source, string.Empty, newFormat: true);
        var proxy = result["outbounds"]![0]!;
        var settings = Assert.IsType<JsonObject>(proxy["settings"]);
        Assert.False(settings.ContainsKey("vnext"));
        Assert.False(settings.ContainsKey("servers"));
        Assert.False(settings.ContainsKey("email"));
        Assert.False(settings.ContainsKey("security"));
        Assert.Equal("edge.example.test", settings["address"]!.GetValue<string>());
        Assert.Equal(443, settings["port"]!.GetValue<int>());
        Assert.Equal("00000000-0000-0000-0000-000000000001", settings["id"]!.GetValue<string>());
        Assert.Equal("none", settings["encryption"]!.GetValue<string>());
        Assert.Equal("xtls-rprx-vision", settings["flow"]!.GetValue<string>());
        Assert.Equal(0, settings["level"]!.GetValue<int>());
        Assert.Equal(string.Empty, proxy["streamSettings"]!["realitySettings"]!["spiderX"]!.GetValue<string>());
        Assert.Equal("test-public-key", proxy["streamSettings"]!["realitySettings"]!["publicKey"]!.GetValue<string>());
    }

    [Test]
    public void LegacyInputCanBeExportedAsFlatSettingsWithoutLosingUserFields()
    {
        var source = FlatVless();
        var legacy = XKeenExportService.NormalizeOutboundsForXKeen(source)["outbounds"]![0]!;
        var converted = XKeenExportService.NormalizeOutboundsForXKeen(legacy, newFormat: true);
        var direct = XKeenExportService.NormalizeOutboundsForXKeen(source, newFormat: true);
        Assert.True(JsonNode.DeepEquals(direct, converted));
    }

    [Test]
    [Arguments("trojan")]
    [Arguments("shadowsocks")]
    public void ServersFormatCanBeConvertedInBothDirections(string protocol)
    {
        var source = new JsonObject
        {
            ["protocol"] = protocol,
            ["settings"] = new JsonObject
            {
                ["address"] = "edge.example.test", ["port"] = 443, ["password"] = "test-password"
            }
        };
        var legacy = XKeenExportService.NormalizeOutboundsForXKeen(source)["outbounds"]![0]!;
        Assert.Equal("test-password", legacy["settings"]!["servers"]![0]!["password"]!.GetValue<string>());
        var converted = XKeenExportService.NormalizeOutboundsForXKeen(legacy, newFormat: true);
        Assert.True(JsonNode.DeepEquals(source["settings"], converted["outbounds"]![0]!["settings"]));
    }

    [Test]
    public void FlatteningDoesNotSilentlyDiscardMultipleUsers()
    {
        var source = JsonNode.Parse("""
        {
          "protocol": "vless",
          "settings": { "vnext": [{
            "address": "edge.example.test", "port": 443,
            "users": [{ "id": "first" }, { "id": "second" }]
          }] }
        }
        """)!;
        Assert.Throws<InvalidOperationException>(
            () => XKeenExportService.NormalizeOutboundsForXKeen(source, newFormat: true));
    }

    private static JsonNode FlatVless() => JsonNode.Parse("""
    {
      "tag": "proxy", "protocol": "vless",
      "settings": {
        "address": "edge.example.test", "port": 443,
        "id": "00000000-0000-0000-0000-000000000001",
        "email": "test@example.test", "security": "auto",
        "encryption": "none", "flow": "xtls-rprx-vision"
      },
      "streamSettings": {
        "network": "raw", "security": "reality",
        "realitySettings": {
          "show": false, "serverName": "www.example.test", "fingerprint": "chrome",
          "publicKey": "test-public-key", "shortId": "00", "spiderX": "/profile", "mldsa65Verify": ""
        }
      },
      "mux": { "enabled": false }
    }
    """)!;
}
