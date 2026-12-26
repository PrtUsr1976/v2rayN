using System.IO.Compression;

namespace ServiceLib.Services;

public sealed record XKeenServerReference(string SubscriptionName, string ServerPrefix, string? SpiderXOverride = null);

public sealed record XKeenSetDefinition(string Name, IReadOnlyList<XKeenServerReference> Servers);

public sealed record XKeenExportResult(IReadOnlyList<string> Errors)
{
    public bool Success => Errors.Count == 0;

    public string GetMessage()
    {
        return Success
            ? "Экспорт конфигов успешно завершен!"
            : "Экспорт конфигов завершен с ошибками:" + Environment.NewLine + Environment.NewLine
              + string.Join(Environment.NewLine, Errors.Select(error => "• " + error));
    }
}

public class XKeenExportService
{
    public const string SettingsFileName = "xkeen_sets.ini";
    public const string OutputDirectoryName = "xkeen_sets";

    public async Task<XKeenExportResult> ExportAsync(string applicationDirectory)
    {
        var errors = new List<string>();
        var settingsPath = Path.Combine(applicationDirectory, SettingsFileName);
        if (!File.Exists(settingsPath))
        {
            return new([$"Файл {SettingsFileName} не найден рядом с программой."]);
        }

        IReadOnlyList<XKeenSetDefinition> sets;
        var newFormat = false;
        try
        {
            var parseResult = Parse(File.ReadAllLines(settingsPath));
            sets = parseResult.Sets;
            newFormat = parseResult.NewFormat;
            errors.AddRange(parseResult.Errors);
        }
        catch (Exception ex)
        {
            Logging.SaveLog(nameof(XKeenExportService), ex);
            return new([$"Не удалось прочитать {SettingsFileName}: {ex.Message}"]);
        }

        if (sets.Count == 0)
        {
            errors.Add($"В {SettingsFileName} не найдено ни одного набора.");
            return new(errors);
        }

        var outputDirectory = Path.Combine(applicationDirectory, OutputDirectoryName);
        try
        {
            if (Directory.Exists(outputDirectory))
            {
                Directory.Delete(outputDirectory, true);
            }
            Directory.CreateDirectory(outputDirectory);
        }
        catch (Exception ex)
        {
            Logging.SaveLog(nameof(XKeenExportService), ex);
            errors.Add($"Не удалось пересоздать папку {OutputDirectoryName}: {ex.Message}");
            return new(errors);
        }

        var subscriptions = await AppManager.Instance.SubItems() ?? [];
        var subscriptionMap = subscriptions
            .GroupBy(item => item.Remarks, StringComparer.OrdinalIgnoreCase)
            .ToDictionary(group => group.Key, group => group.First(), StringComparer.OrdinalIgnoreCase);
        var profilesCache = new Dictionary<string, List<ProfileItem>>();

        try
        {
            foreach (var set in sets)
            {
            var setDirectory = Path.Combine(outputDirectory, NormalizeSetDirectoryName(set.Name));
            Directory.CreateDirectory(setDirectory);
            var readmeNames = new List<string>();
            var readmeLinks = new List<string>();

            for (var index = 0; index < set.Servers.Count; index++)
            {
                var reference = set.Servers[index];
                var position = index + 1;
                var itemDirectory = Path.Combine(setDirectory, position.ToString());
                Directory.CreateDirectory(itemDirectory);

                if (!subscriptionMap.TryGetValue(reference.SubscriptionName, out var subscription))
                {
                    errors.Add($"{set.Name}, папка {position}: подписка «{reference.SubscriptionName}» не найдена.");
                    readmeNames.Add($"{position} - НЕ НАЙДЕН ({reference.SubscriptionName}/{reference.ServerPrefix})");
                    continue;
                }

                if (!profilesCache.TryGetValue(subscription.Id, out var profiles))
                {
                    profiles = await AppManager.Instance.ProfileItems(subscription.Id) ?? [];
                    profilesCache[subscription.Id] = profiles;
                }

                var profile = FindProfile(profiles, reference.ServerPrefix);
                if (profile is null)
                {
                    errors.Add($"{set.Name}, папка {position}: сервер «{reference.ServerPrefix}.*» "
                               + $"не найден в подписке «{reference.SubscriptionName}».");
                    readmeNames.Add($"{position} - НЕ НАЙДЕН ({reference.SubscriptionName}/{reference.ServerPrefix})");
                    continue;
                }

                try
                {
                    var originalLink = FindOriginalVlessLink(
                        applicationDirectory,
                        reference.SubscriptionName,
                        profile);
                    var spiderXOverride = reference.SpiderXOverride
                                          ?? GetSpiderXFromOriginalLink(originalLink);
                    var json = await BuildOutboundsJsonAsync(
                        AppManager.Instance.Config,
                        profile,
                        spiderXOverride,
                        newFormat);
                    await File.WriteAllTextAsync(Path.Combine(itemDirectory, "04_outbounds.json"), json);
                    readmeNames.Add($"{position} - {profile.Remarks}({reference.SubscriptionName})");
                    var link = originalLink ?? FmtHandler.GetShareUri(profile);
                    if (link.IsNotEmpty())
                    {
                        readmeLinks.Add(link);
                    }
                }
                catch (Exception ex)
                {
                    Logging.SaveLog(nameof(XKeenExportService), ex);
                    errors.Add($"{set.Name}, папка {position}: ошибка экспорта "
                               + $"«{reference.SubscriptionName}/{reference.ServerPrefix}»: {ex.Message}");
                    readmeNames.Add($"{position} - ОШИБКА ({reference.SubscriptionName}/{reference.ServerPrefix})");
                }
            }

            var readme = FormatReadmeNames(readmeNames)
                         + Environment.NewLine + Environment.NewLine
                         + string.Join(Environment.NewLine, readmeLinks)
                         + Environment.NewLine;
                await File.WriteAllTextAsync(Path.Combine(setDirectory, "readme.txt"), readme);
                var setName = NormalizeSetDirectoryName(set.Name);
                CreateSetArchive(
                    setDirectory,
                    Path.Combine(outputDirectory, $"{setName}.zip"),
                    set.Servers.Count);
            }
        }
        catch (Exception ex)
        {
            Logging.SaveLog(nameof(XKeenExportService), ex);
            errors.Add($"Ошибка создания файлов XKeen: {ex.Message}");
        }

        return new(errors);
    }

    public static string FormatReadmeNames(IEnumerable<string> names)
    {
        return string.Join(
            Environment.NewLine,
            names.Chunk(2).Select(pair => string.Join(", ", pair)));
    }

    public static (IReadOnlyList<XKeenSetDefinition> Sets, IReadOnlyList<string> Errors, bool NewFormat) Parse(
        IEnumerable<string> lines)
    {
        var sets = new List<XKeenSetDefinition>();
        var errors = new List<string>();
        string? currentName = null;
        List<XKeenServerReference>? currentServers = null;
        var lineNumber = 0;
        var newFormat = false;
        var inParams = false;

        foreach (var sourceLine in lines)
        {
            lineNumber++;
            var line = sourceLine.Trim();
            if (line.Length == 0 || line.StartsWith('#') || line.StartsWith(';'))
            {
                continue;
            }

            if (line.Equals("[Params]", StringComparison.OrdinalIgnoreCase))
            {
                if (currentName is not null && currentServers is not null)
                {
                    sets.Add(new(currentName, currentServers));
                }
                currentName = null;
                currentServers = null;
                inParams = true;
                continue;
            }

            if (inParams && !line.StartsWith('['))
            {
                var parameter = Regex.Match(line, @"^new_format\s*=\s*([01])$", RegexOptions.IgnoreCase);
                if (parameter.Success)
                {
                    newFormat = parameter.Groups[1].Value == "1";
                }
                else
                {
                    errors.Add($"Строка {lineNumber}: ожидается new_format=0 или new_format=1 в секции [Params].");
                }
                continue;
            }

            var sectionMatch = Regex.Match(line, @"^\[(set\.\d+)\]$", RegexOptions.IgnoreCase);
            if (sectionMatch.Success)
            {
                if (currentName is not null && currentServers is not null)
                {
                    sets.Add(new(currentName, currentServers));
                }
                inParams = false;
                currentName = sectionMatch.Groups[1].Value;
                currentServers = [];
                continue;
            }

            if (currentServers is null)
            {
                errors.Add($"Строка {lineNumber}: параметр находится вне секции [set.N].");
                continue;
            }

            var contentMatch = Regex.Match(
                line,
                @"^content\s*=\s*([^(]+?)\s*\(([^)]*)\)\s*(?:,\s*spx\s*=\s*""([^""]*)"")?\s*$",
                RegexOptions.IgnoreCase);
            if (!contentMatch.Success)
            {
                errors.Add($"Строка {lineNumber}: неверный формат «{line}».");
                continue;
            }

            var subscriptionName = contentMatch.Groups[1].Value.Trim();
            var serverNames = contentMatch.Groups[2].Value
                .Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
            if (subscriptionName.Length == 0 || serverNames.Length == 0)
            {
                errors.Add($"Строка {lineNumber}: не указана подписка или список серверов.");
                continue;
            }

            var spiderXOverride = contentMatch.Groups[3].Success
                ? contentMatch.Groups[3].Value
                : null;
            currentServers.AddRange(serverNames.Select(name =>
                new XKeenServerReference(subscriptionName, name, spiderXOverride)));
        }

        if (currentName is not null && currentServers is not null)
        {
            sets.Add(new(currentName, currentServers));
        }

        return (sets, errors, newFormat);
    }

    public static ProfileItem? FindProfile(IEnumerable<ProfileItem> profiles, string serverPrefix)
    {
        var profileList = profiles.ToList();
        var selector = serverPrefix.Trim();
        var addressPrefix = selector + ".";
        var addressMatch = profileList.FirstOrDefault(profile =>
            profile.Address.StartsWith(addressPrefix, StringComparison.OrdinalIgnoreCase));
        if (addressMatch is not null)
        {
            return addressMatch;
        }

        var nameConditions = selector.Split(
            "&&",
            StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        if (nameConditions.Length == 0)
        {
            return null;
        }

        return profileList.FirstOrDefault(profile =>
        {
            var remarks = profile.Remarks ?? string.Empty;
            return nameConditions.All(condition =>
                Regex.IsMatch(
                    remarks,
                    $@"(?<![\p{{L}}\p{{N}}]){Regex.Escape(condition)}(?![\p{{L}}\p{{N}}])",
                    RegexOptions.IgnoreCase | RegexOptions.CultureInvariant));
        });
    }

    public static string? FindOriginalVlessLink(
        string applicationDirectory,
        string subscriptionName,
        ProfileItem profile)
    {
        var fileName = SubscriptionVlessExportService.GetSafeFileName(subscriptionName) + ".txt";
        var filePath = Path.Combine(applicationDirectory, "subs_links", fileName);
        if (!File.Exists(filePath))
        {
            return null;
        }

        foreach (var line in File.ReadLines(filePath))
        {
            var link = line.Trim();
            if (!Uri.TryCreate(link, UriKind.Absolute, out var uri)
                || !uri.Scheme.Equals("vless", StringComparison.OrdinalIgnoreCase)
                || !uri.Host.Equals(profile.Address, StringComparison.OrdinalIgnoreCase))
            {
                continue;
            }

            if (profile.Port > 0 && uri.Port != profile.Port)
            {
                continue;
            }

            return link;
        }

        return null;
    }

    public static string? GetSpiderXFromOriginalLink(string? link)
    {
        if (link is null || !Uri.TryCreate(link, UriKind.Absolute, out var uri))
        {
            return null;
        }

        foreach (var parameter in uri.Query.TrimStart('?').Split('&', StringSplitOptions.RemoveEmptyEntries))
        {
            var parts = parameter.Split('=', 2);
            if (!parts[0].Equals("spx", StringComparison.OrdinalIgnoreCase))
            {
                continue;
            }

            return parts.Length == 1 ? string.Empty : Uri.UnescapeDataString(parts[1]);
        }

        return "/";
    }

    public static JsonObject NormalizeOutboundsForXKeen(JsonNode sourceProxy, string? spiderXOverride = null, bool newFormat = false)
    {
        var proxy = sourceProxy.DeepClone();
        proxy["tag"] = "vless-reality";
        proxy.AsObject().Remove("mux");

        if (proxy["settings"] is JsonObject settings)
        {
            proxy["settings"] = FormatProxySettings((JsonObject)settings.DeepClone(), proxy["protocol"]?.GetValue<string>(), newFormat);
        }

        if (proxy["streamSettings"] is JsonObject streamSettings)
        {
            if (streamSettings["network"]?.GetValue<string>() == nameof(ETransport.raw))
            {
                streamSettings["network"] = Global.RawNetworkAlias;
            }

            if (streamSettings["realitySettings"] is JsonObject realitySettings)
            {
                realitySettings.Remove("show");
                if (spiderXOverride is not null)
                {
                    realitySettings["spiderX"] = spiderXOverride;
                }

                if (realitySettings["mldsa65Verify"]?.GetValue<string>().IsNullOrEmpty() != false)
                {
                    realitySettings.Remove("mldsa65Verify");
                }
            }
        }

        var direct = new JsonObject
        {
            ["tag"] = "direct",
            ["protocol"] = "freedom"
        };
        var block = new JsonObject
        {
            ["tag"] = "block",
            ["protocol"] = "blackhole",
            ["settings"] = new JsonObject
            {
                ["response"] = new JsonObject
                {
                    ["type"] = "http"
                }
            }
        };

        return new JsonObject
        {
            ["outbounds"] = new JsonArray(proxy, direct, block)
        };
    }
    private static JsonObject FormatProxySettings(JsonObject settings, string? protocol, bool newFormat)
    {
        var usesVnext = protocol is "vless" or "vmess" || settings["vnext"] is JsonArray;
        var usesServers = protocol is "shadowsocks" or "trojan" or "socks" or "http"
                          || settings["servers"] is JsonArray;
        if (!usesVnext && !usesServers)
        {
            return settings;
        }

        var arrayName = usesVnext ? "vnext" : "servers";
        if (newFormat && settings[arrayName] is JsonArray endpoints)
        {
            var endpoint = SingleSettingsObject(endpoints, arrayName);
            var flat = new JsonObject();
            foreach (var pair in settings.Where(pair => pair.Key != arrayName))
            {
                flat[pair.Key] = pair.Value?.DeepClone();
            }
            foreach (var pair in endpoint.Where(pair => pair.Key != "users"))
            {
                flat[pair.Key] = pair.Value?.DeepClone();
            }
            if (endpoint["users"] is JsonArray users)
            {
                foreach (var pair in SingleSettingsObject(users, "users"))
                {
                    flat[pair.Key] = pair.Value?.DeepClone();
                }
            }
            settings = flat;
        }
        else if (!newFormat && settings[arrayName] is not JsonArray)
        {
            var endpoint = new JsonObject();
            if (usesVnext)
            {
                endpoint["address"] = settings["address"]?.DeepClone();
                endpoint["port"] = settings["port"]?.DeepClone();
                var user = new JsonObject();
                foreach (var pair in settings.Where(pair => pair.Key is not ("address" or "port")))
                {
                    user[pair.Key] = pair.Value?.DeepClone();
                }
                endpoint["users"] = new JsonArray(user);
            }
            else
            {
                foreach (var pair in settings)
                {
                    endpoint[pair.Key] = pair.Value?.DeepClone();
                }
                if ((protocol is "socks" or "http") && (settings["user"] != null || settings["pass"] != null))
                {
                    var user = new JsonObject();
                    foreach (var key in new[] { "user", "pass", "level", "email" })
                    {
                        if (endpoint.TryGetPropertyValue(key, out var value))
                        {
                            endpoint.Remove(key);
                            user[key] = value;
                        }
                    }
                    endpoint["users"] = new JsonArray(user);
                }
            }
            settings = new JsonObject { [arrayName] = new JsonArray(endpoint) };
        }

        if (usesVnext)
        {
            if (settings["vnext"] is JsonArray vnext)
            {
                foreach (var endpoint in vnext.OfType<JsonObject>())
                {
                    if (endpoint["users"] is JsonArray users)
                    {
                        foreach (var user in users.OfType<JsonObject>())
                        {
                            NormalizeUser(user);
                        }
                    }
                }
            }
            else
            {
                NormalizeUser(settings);
            }
        }
        return settings;
    }

    private static JsonObject SingleSettingsObject(JsonArray items, string name)
    {
        if (items.Count != 1 || items[0] is not JsonObject item)
        {
            throw new InvalidOperationException($"Нельзя преобразовать {name}: требуется ровно один объект.");
        }
        return item;
    }

    private static void NormalizeUser(JsonObject user)
    {
        user.Remove("email");
        user.Remove("security");
        user["level"] = 0;
    }

    public static void CreateSetArchive(string setDirectory, string archivePath, int folderCount)
    {
        if (File.Exists(archivePath))
        {
            File.Delete(archivePath);
        }

        using var archive = ZipFile.Open(archivePath, ZipArchiveMode.Create);
        for (var position = 1; position <= folderCount; position++)
        {
            var itemDirectory = Path.Combine(setDirectory, position.ToString());
            var archiveDirectory = $"{position}/";
            archive.CreateEntry(archiveDirectory);

            if (!Directory.Exists(itemDirectory))
            {
                continue;
            }

            foreach (var filePath in Directory.GetFiles(itemDirectory, "*", SearchOption.AllDirectories))
            {
                var relativePath = Path.GetRelativePath(itemDirectory, filePath).Replace('\\', '/');
                archive.CreateEntryFromFile(
                    filePath,
                    archiveDirectory + relativePath,
                    CompressionLevel.Optimal);
            }
        }

        var readmePath = Path.Combine(setDirectory, "readme.txt");
        if (File.Exists(readmePath))
        {
            archive.CreateEntryFromFile(readmePath, "readme.txt", CompressionLevel.Optimal);
        }
    }

    private static async Task<string> BuildOutboundsJsonAsync(
        Config config,
        ProfileItem profile,
        string? spiderXOverride,
        bool newFormat)
    {
        var builderResult = await CoreConfigContextBuilder.Build(config, profile);
        var result = new CoreConfigV2rayService(builderResult.Context).GenerateClientConfigContent();
        if (!result.Success || result.Data is null)
        {
            throw new InvalidOperationException(result.Msg ?? "Не удалось сформировать конфигурацию Xray.");
        }

        var root = JsonNode.Parse(result.Data.ToString() ?? string.Empty) as JsonObject
                   ?? throw new InvalidOperationException("Генератор вернул некорректный JSON.");
        var sourceOutbounds = root["outbounds"] as JsonArray
                              ?? throw new InvalidOperationException("В конфигурации отсутствует outbounds.");
        var proxy = sourceOutbounds.FirstOrDefault(node =>
            node?["protocol"]?.GetValue<string>() is not ("freedom" or "blackhole" or "dns"));
        if (proxy is null)
        {
            throw new InvalidOperationException("Прокси-outbound не сформирован.");
        }

        return JsonUtils.Serialize(NormalizeOutboundsForXKeen(proxy, spiderXOverride, newFormat));
    }

    private static string NormalizeSetDirectoryName(string sectionName)
    {
        return sectionName.Replace('.', '_').ToLowerInvariant();
    }
}
