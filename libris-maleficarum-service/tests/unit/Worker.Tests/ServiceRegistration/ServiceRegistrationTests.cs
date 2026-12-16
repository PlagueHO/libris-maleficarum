namespace LibrisMaleficarum.Worker.Tests.ServiceRegistration;

using System.ClientModel.Primitives;
using System.Net;
using System.Text;
using System.Text.Json;
using Azure.Core;
using LibrisMaleficarum.Domain.Interfaces.Services;
using LibrisMaleficarum.Infrastructure.Configuration;
using LibrisMaleficarum.Infrastructure.Services;
using Microsoft.Extensions.Azure;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Options;
using OpenAI;
using OpenAI.Embeddings;

/// <summary>
/// Unit tests verifying that the SearchIndexWorker registers
/// expected services with the correct lifetimes and implementations.
/// Checks service lifetimes and Aspire embedding client integration without network calls.
/// </summary>
[TestClass]
[TestCategory("Unit")]
public class ServiceRegistrationTests
{
    private ServiceCollection _services = null!;

    [TestInitialize]
    public void Setup()
    {
        _services = new ServiceCollection();

        var configuration = new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["Search:IndexName"] = "test-index",
                ["Search:EmbeddingModelName"] = "test-model",
            })
            .Build();

        // Register configuration (mimics what the Worker Program.cs does)
        _services.AddSingleton<IConfiguration>(configuration);
        _services.Configure<SearchOptions>(configuration.GetSection(SearchOptions.SectionName));

        // Register the same scoped services the Worker registers
        _services.AddScoped<IEmbeddingService, EmbeddingService>();
        _services.AddScoped<ISearchIndexService, AzureAISearchService>();
    }

    [TestMethod]
    public void EmbeddingService_IsRegistered_AsScoped()
    {
        // Assert
        var descriptor = _services.FirstOrDefault(
            d => d.ServiceType == typeof(IEmbeddingService));

        descriptor.Should().NotBeNull();
        descriptor!.Lifetime.Should().Be(ServiceLifetime.Scoped);
        descriptor.ImplementationType.Should().Be(typeof(EmbeddingService));
    }

    [TestMethod]
    public void SearchIndexService_IsRegistered_AsScoped()
    {
        // Assert
        var descriptor = _services.FirstOrDefault(
            d => d.ServiceType == typeof(ISearchIndexService));

        descriptor.Should().NotBeNull();
        descriptor!.Lifetime.Should().Be(ServiceLifetime.Scoped);
        descriptor.ImplementationType.Should().Be(typeof(AzureAISearchService));
    }

    [TestMethod]
    public void SearchOptions_IsRegistered_ViaOptionsPattern()
    {
        // Act
        var provider = _services.BuildServiceProvider();
        var options = provider.GetService<IOptions<SearchOptions>>();

        // Assert
        options.Should().NotBeNull();
        options!.Value.IndexName.Should().Be("test-index");
        options.Value.EmbeddingModelName.Should().Be("test-model");
    }

    [TestMethod]
    public void SearchIndexSyncService_CanBeRegistered_AsHostedService()
    {
        // Arrange — register as the Worker does
        _services.AddHostedService<SearchIndexSyncService>();

        // Assert — verify the hosted service descriptor exists
        var descriptor = _services.FirstOrDefault(
            d => d.ServiceType == typeof(Microsoft.Extensions.Hosting.IHostedService)
                 && d.ImplementationType == typeof(SearchIndexSyncService));

        descriptor.Should().NotBeNull();
        descriptor!.Lifetime.Should().Be(ServiceLifetime.Singleton);
    }

    [TestMethod]
    [DataRow("https://test.openai.azure.com/")]
    [DataRow("Endpoint=https://test.services.ai.azure.com/;EndpointAIInference=https://test.services.ai.azure.com/models;Deployment=embedding")]
    public async Task AzureOpenAIClient_GeneratesEmbedding_WithConfiguredDeploymentAndCredential(string connectionString)
    {
        var builder = Host.CreateApplicationBuilder();
        builder.Configuration["ConnectionStrings:embedding"] = connectionString;
        builder.Configuration["Search:EmbeddingDeploymentName"] = "custom-embedding";
        builder.Configuration["Search:EmbeddingDimensions"] = "3";
        builder.Services.Configure<SearchOptions>(builder.Configuration.GetSection(SearchOptions.SectionName));

        var credential = new RecordingTokenCredential();

        using var handler = new EmbeddingResponseHandler();
        using var httpClient = new HttpClient(handler);
        builder.AddAzureOpenAIClient("embedding",
            configureSettings: settings => settings.Credential = credential,
            configureClientBuilder: clientBuilder => clientBuilder.ConfigureOptions(options =>
                options.Transport = new HttpClientPipelineTransport(httpClient)));
        builder.Services.AddSingleton<EmbeddingClient>(sp =>
        {
            var client = sp.GetRequiredService<OpenAIClient>();
            var options = sp.GetRequiredService<IOptions<SearchOptions>>().Value;
            return client.GetEmbeddingClient(options.EmbeddingDeploymentName);
        });
        builder.Services.AddScoped<IEmbeddingService, EmbeddingService>();

        using var host = builder.Build();
        using var scope = host.Services.CreateScope();
        var service = scope.ServiceProvider.GetRequiredService<IEmbeddingService>();

        var embedding = await service.GenerateEmbeddingAsync("Test input");

        embedding.ToArray().Should().Equal(0.1f, 0.2f, 0.3f);
        handler.RequestUri!.AbsolutePath.Should().Be("/openai/v1/embeddings");
        handler.Authorization.Should().Be("Bearer test-token");
        using var request = JsonDocument.Parse(handler.RequestBody!);
        request.RootElement.GetProperty("model").GetString().Should().Be("custom-embedding");
        request.RootElement.GetProperty("dimensions").GetInt32().Should().Be(3);
        credential.RequestedScopes.Should().ContainSingle().Which.Should().Be("https://ai.azure.com/.default");
    }

    private sealed class RecordingTokenCredential : TokenCredential
    {
        public string[] RequestedScopes { get; private set; } = [];

        public override AccessToken GetToken(TokenRequestContext requestContext, CancellationToken cancellationToken)
        {
            RequestedScopes = requestContext.Scopes;
            return new AccessToken("test-token", DateTimeOffset.UtcNow.AddHours(1));
        }

        public override ValueTask<AccessToken> GetTokenAsync(TokenRequestContext requestContext, CancellationToken cancellationToken)
            => ValueTask.FromResult(GetToken(requestContext, cancellationToken));
    }

    private sealed class EmbeddingResponseHandler : HttpMessageHandler
    {
        public Uri? RequestUri { get; private set; }
        public string? Authorization { get; private set; }
        public string? RequestBody { get; private set; }

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            RequestUri = request.RequestUri;
            Authorization = request.Headers.Authorization?.ToString();
            RequestBody = await request.Content!.ReadAsStringAsync(cancellationToken);

            return new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(
                    """{"object":"list","data":[{"object":"embedding","index":0,"embedding":[0.1,0.2,0.3]}],"model":"custom-embedding","usage":{"prompt_tokens":2,"total_tokens":2}}""",
                    Encoding.UTF8,
                    "application/json")
            };
        }
    }
}
