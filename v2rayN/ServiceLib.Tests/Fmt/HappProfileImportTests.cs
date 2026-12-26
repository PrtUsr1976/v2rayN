using Assert = Xunit.Assert;

namespace ServiceLib.Tests.Fmt;

public class HappProfileImportTests
{
    [Test]
    public void V2rayResolveFull_ShouldDetectSocksInboundPort()
    {
        const string config =
            """
            {
              "remarks": "HAPP profile",
              "inbounds": [
                { "listen": "127.0.0.1", "port": 10809, "protocol": "http" },
                { "listen": "127.0.0.1", "port": 10808, "protocol": "SOCKS" }
              ],
              "outbounds": [{ "tag": "proxy", "protocol": "vless", "settings": { "address": "edge.example.test", "port": 443 } }],
              "routing": {}
            }
            """;

        var profile = V2rayFmt.ResolveFull(config, null);

        try
        {
            Assert.NotNull(profile);
            Assert.Equal(10808, profile!.PreSocksPort);
        }
        finally
        {
            DeleteTemporaryConfig(profile?.Address);
        }
    }

    [Test]
    public void V2rayResolveFull_ShouldLeavePreSocksPortEmptyWithoutSocksInbound()
    {
        const string config =
            """
            {
              "inbounds": [
                { "listen": "127.0.0.1", "port": 10809, "protocol": "http" }
              ],
              "outbounds": [{ "tag": "proxy", "protocol": "vless", "settings": { "address": "edge.example.test", "port": 443 } }],
              "routing": {}
            }
            """;

        var profile = V2rayFmt.ResolveFull(config, null);

        try
        {
            Assert.NotNull(profile);
            Assert.Null(profile!.PreSocksPort);
        }
        finally
        {
            DeleteTemporaryConfig(profile?.Address);
        }
    }

    [Test]
    public void V2rayResolveFullArray_ShouldDetectPortForEachConfiguration()
    {
        const string configs =
            """
            [
              {
                "inbounds": [{ "port": 10808, "protocol": "socks" }],
                "outbounds": [{ "tag": "proxy", "protocol": "vless", "settings": { "address": "edge.example.test", "port": 443 } }],
                "routing": {}
              },
              {
                "inbounds": [{ "port": 20808, "protocol": "socks" }],
                "outbounds": [{ "tag": "proxy", "protocol": "vless", "settings": { "address": "edge.example.test", "port": 443 } }],
                "routing": {}
              }
            ]
            """;

        var profiles = V2rayFmt.ResolveToCustom(configs, "HAPP");

        try
        {
            Assert.NotNull(profiles);
            Assert.Equal(new int?[] { 10808, 20808 }, profiles!.Select(x => x.PreSocksPort));
        }
        finally
        {
            foreach (var profile in profiles ?? [])
            {
                DeleteTemporaryConfig(profile.Address);
            }
        }
    }

    private static void DeleteTemporaryConfig(string? fileName)
    {
        if (fileName.IsNotEmpty() && File.Exists(fileName))
        {
            File.Delete(fileName);
        }
    }

}
