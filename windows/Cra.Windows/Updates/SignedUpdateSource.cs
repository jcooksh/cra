using System.IO;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Velopack;
using Velopack.Logging;
using Velopack.Sources;

namespace Cra.Windows.Updates;

internal sealed class SignedUpdateSource(Uri baseUri, byte[] publicKey) : SimpleWebSource(baseUri)
{
    private static readonly HttpClient FeedClient = new()
    {
        Timeout = TimeSpan.FromSeconds(30),
        MaxResponseContentBufferSize = 1024 * 1024
    };

    public override async Task<VelopackAssetFeed> GetReleaseFeed(
        IVelopackLogger logger,
        string? appId,
        string channel,
        Guid? stagingId = null,
        VelopackAsset? latestLocalRelease = null)
    {
        var feedUrl = new Uri(BaseUri, $"Cra-updates-{channel}.json");
        using var envelope = JsonDocument.Parse(await FeedClient.GetByteArrayAsync(feedUrl).ConfigureAwait(false));
        var payload = envelope.RootElement.GetProperty("payload").GetBytesFromBase64();
        var signature = envelope.RootElement.GetProperty("signature").GetBytesFromBase64();

        using var key = ECDsa.Create();
        key.ImportSubjectPublicKeyInfo(publicKey, out var keyLength);
        if (keyLength != publicKey.Length ||
            !key.VerifyData(payload, signature, HashAlgorithmName.SHA256, DSASignatureFormat.Rfc3279DerSequence))
        {
            throw new CryptographicException("Cra update feed signature is invalid.");
        }

        using var signed = JsonDocument.Parse(payload);
        if (signed.RootElement.GetProperty("channel").GetString() != channel)
            throw new InvalidDataException("Cra update feed belongs to a different release channel.");

        var feed = VelopackAssetFeed.FromJson(signed.RootElement.GetProperty("feed").GetRawText());
        foreach (var asset in feed.Assets)
        {
            if (asset.Type != VelopackAssetType.Full ||
                !string.Equals(asset.PackageId, appId, StringComparison.OrdinalIgnoreCase) ||
                asset.Version is null ||
                asset.Size <= 0 ||
                !Regex.IsMatch(asset.FileName ?? "", @"\A[A-Za-z0-9._-]+\.nupkg\z") ||
                !Regex.IsMatch(asset.SHA256 ?? "", @"\A[0-9A-Fa-f]{64}\z"))
            {
                throw new InvalidDataException("Cra update feed contains an invalid package.");
            }
        }
        return feed;
    }
}
